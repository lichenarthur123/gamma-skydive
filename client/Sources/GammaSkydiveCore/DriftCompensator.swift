import CoreGraphics
import Foundation
import ImageIO

/// Estimates whole-screen translation between the frame the model saw and a
/// newer capture taken just before a coordinate action executes. Pure image
/// math on grayscale images; no knowledge of any app or page.
public enum DriftCompensator {
    public static let defaultMaxEdge = 640
    public static let defaultMinShiftPx = 6
    public static let defaultMaxShiftPx = 400
    public static let defaultMinTexture: Double = 2.0
    public static let defaultConfidenceRatio: Double = 0.8
    public static let minOverlapFraction: Double = 0.5

    public struct GrayImage: Equatable, Sendable {
        public let width: Int
        public let height: Int
        public let pixels: [UInt8]

        public init(width: Int, height: Int, pixels: [UInt8]) {
            self.width = width
            self.height = height
            self.pixels = pixels
        }
    }

    public struct Estimate: Equatable, Sendable {
        /// Shift in grayscale-image pixels: old content at (x, y) appears at (x + dx, y + dy).
        public let dx: Int
        public let dy: Int
        public let bestCost: Double
        public let zeroCost: Double
        public let texture: Double

        public var confidence: Double {
            guard zeroCost > 0 else { return 0 }
            return max(0, 1 - bestCost / zeroCost)
        }

        public var improvesOverZero: Bool {
            zeroCost > 0 && bestCost < zeroCost * DriftCompensator.defaultConfidenceRatio
        }
    }

    public enum MatchResult: Equatable, Sendable {
        case match(Estimate)
        case rejected(Estimate)
        case lowTexture(texture: Double)
        case unusable
    }

    public enum CompensationResult: Equatable, Sendable {
        case applied(dx: Int, dy: Int, confidence: Double)
        /// Reason token for the `drift: skip <reason>` event.
        case skipped(reason: String)
    }

    // MARK: - Grayscale decode

    /// Decodes a JPEG into a grayscale image with the longest side capped at
    /// `maxEdge`; row 0 is the top of the frame.
    public static func grayImage(fromJPEG jpeg: Data, maxEdge: Int = defaultMaxEdge) -> GrayImage? {
        guard maxEdge > 0,
              let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let sourceWidth = image.width
        let sourceHeight = image.height
        guard sourceWidth > 0, sourceHeight > 0 else { return nil }
        let longest = max(sourceWidth, sourceHeight)
        let factor = longest > maxEdge ? Double(maxEdge) / Double(longest) : 1
        let width = max(1, Int((Double(sourceWidth) * factor).rounded()))
        let height = max(1, Int((Double(sourceHeight) * factor).rounded()))
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let buffer = Data(bytes: data, count: width * height)
        return GrayImage(width: width, height: height, pixels: [UInt8](buffer))
    }

    // MARK: - Matching

    /// Pyramid SAD search: finds the integer shift (in `old` pixels) that best
    /// aligns `old` with `new`. `new` must have the same dimensions.
    public static func match(from old: GrayImage, to new: GrayImage,
                             maxShiftX: Int, maxShiftY: Int,
                             minTexture: Double = defaultMinTexture,
                             confidenceRatio: Double = defaultConfidenceRatio) -> MatchResult
    {
        guard old.width == new.width, old.height == new.height,
              old.width >= 16, old.height >= 16,
              old.pixels.count == old.width * old.height,
              new.pixels.count == new.width * new.height
        else { return .unusable }

        let oldTexture = textureScore(old)
        let newTexture = textureScore(new)
        let texture = min(oldTexture, newTexture)
        if texture < minTexture { return .lowTexture(texture: texture) }

        var oldLevels = [old]
        var newLevels = [new]
        while let curOld = oldLevels.last, let curNew = newLevels.last,
              curOld.width >= 32, curOld.height >= 32,
              let nextOld = downsample(curOld), let nextNew = downsample(curNew)
        {
            oldLevels.append(nextOld)
            newLevels.append(nextNew)
        }

        let top = oldLevels.count - 1
        let baseW = Double(old.width), baseH = Double(old.height)
        func limits(level: Int) -> (rx: Int, ry: Int) {
            let w = oldLevels[level].width, h = oldLevels[level].height
            let minOverlapW = max(1, Int((Double(w) * minOverlapFraction).rounded(.up)))
            let minOverlapH = max(1, Int((Double(h) * minOverlapFraction).rounded(.up)))
            let scaledX = Int((Double(max(0, maxShiftX)) * Double(w) / baseW).rounded())
            let scaledY = Int((Double(max(0, maxShiftY)) * Double(h) / baseH).rounded())
            return (min(max(0, scaledX), max(0, w - minOverlapW)),
                    min(max(0, scaledY), max(0, h - minOverlapH)))
        }

        var bestDX = 0
        var bestDY = 0
        var bestCost = Double.infinity

        func consider(level: Int, rangeX: ClosedRange<Int>, rangeY: ClosedRange<Int>,
                      stride: Int)
        {
            for dy in rangeY {
                for dx in rangeX {
                    guard let c = cost(oldLevels[level], newLevels[level],
                                       dx: dx, dy: dy, stride: stride) else { continue }
                    if c < bestCost - 1e-9
                        || (abs(c - bestCost) <= 1e-9
                            && abs(dx) + abs(dy) < abs(bestDX) + abs(bestDY))
                    {
                        bestCost = c
                        bestDX = dx
                        bestDY = dy
                    }
                }
            }
        }

        let topLimits = limits(level: top)
        consider(level: top, rangeX: -topLimits.rx...topLimits.rx,
                 rangeY: -topLimits.ry...topLimits.ry,
                 stride: sampleStride(oldLevels[top], fine: top == 0))
        guard bestCost.isFinite else { return .unusable }

        if top > 0 {
            for level in stride(from: top - 1, through: 0, by: -1) {
                let coarseW = Double(oldLevels[level + 1].width)
                let coarseH = Double(oldLevels[level + 1].height)
                let factorX = coarseW > 0 ? Double(oldLevels[level].width) / coarseW : 2
                let factorY = coarseH > 0 ? Double(oldLevels[level].height) / coarseH : 2
                let lim = limits(level: level)
                let centerX = min(max(Int((Double(bestDX) * factorX).rounded()), -lim.rx), lim.rx)
                let centerY = min(max(Int((Double(bestDY) * factorY).rounded()), -lim.ry), lim.ry)
                let rangeX = max(-lim.rx, centerX - 2)...min(lim.rx, centerX + 2)
                let rangeY = max(-lim.ry, centerY - 2)...min(lim.ry, centerY + 2)
                bestCost = .infinity
                bestDX = centerX
                bestDY = centerY
                consider(level: level, rangeX: rangeX, rangeY: rangeY,
                         stride: sampleStride(oldLevels[level], fine: level == 0))
            }
        }

        let finalStride = max(1, min(old.width, old.height) / 300)
        guard let finalBest = cost(old, new, dx: bestDX, dy: bestDY, stride: finalStride),
              let zeroCost = zeroShiftCost(old, new, overlapOfDX: bestDX, dy: bestDY,
                                           stride: finalStride)
        else { return .unusable }
        let estimate = Estimate(dx: bestDX, dy: bestDY, bestCost: finalBest,
                                zeroCost: zeroCost, texture: texture)
        if zeroCost > 0, finalBest < zeroCost * confidenceRatio {
            return .match(estimate)
        }
        return .rejected(estimate)
    }

    // MARK: - Frame-level compensation

    /// Decides whether a coordinate action should be shifted from the model
    /// frame to the newer frame, and by how many original frame pixels.
    public static func compensate(oldJPEG: Data, newJPEG: Data,
                                  frameWidth: Int, frameHeight: Int,
                                  newWidth: Int, newHeight: Int,
                                  maxShiftPx: Int,
                                  minShiftPx: Int = defaultMinShiftPx,
                                  maxEdge: Int = defaultMaxEdge) -> CompensationResult
    {
        guard frameWidth > 0, frameHeight > 0,
              frameWidth == newWidth, frameHeight == newHeight else {
            return .skipped(reason: "size_mismatch")
        }
        if oldJPEG == newJPEG { return .skipped(reason: "below_min") }
        guard let oldGray = grayImage(fromJPEG: oldJPEG, maxEdge: maxEdge),
              let newGray = grayImage(fromJPEG: newJPEG, maxEdge: maxEdge) else {
            return .skipped(reason: "decode_failed")
        }
        guard oldGray.width == newGray.width, oldGray.height == newGray.height else {
            return .skipped(reason: "size_mismatch")
        }
        let scaleX = Double(oldGray.width) / Double(frameWidth)
        let scaleY = Double(oldGray.height) / Double(frameHeight)
        let maxGrayX = max(0, Int((Double(maxShiftPx) * scaleX).rounded()))
        let maxGrayY = max(0, Int((Double(maxShiftPx) * scaleY).rounded()))

        let result = match(from: oldGray, to: newGray, maxShiftX: maxGrayX, maxShiftY: maxGrayY)
        switch result {
        case .lowTexture:
            return .skipped(reason: "low_texture")
        case .unusable:
            return .skipped(reason: "decode_failed")
        case .rejected(let estimate):
            let dx = pixelShift(estimate.dx, grayLength: oldGray.width, frameLength: frameWidth)
            let dy = pixelShift(estimate.dy, grayLength: oldGray.height, frameLength: frameHeight)
            if max(abs(dx), abs(dy)) < minShiftPx { return .skipped(reason: "below_min") }
            return .skipped(reason: "no_confident_match")
        case .match(let estimate):
            let dx = pixelShift(estimate.dx, grayLength: oldGray.width, frameLength: frameWidth)
            let dy = pixelShift(estimate.dy, grayLength: oldGray.height, frameLength: frameHeight)
            let magnitude = max(abs(dx), abs(dy))
            if magnitude < minShiftPx { return .skipped(reason: "below_min") }
            if magnitude > maxShiftPx { return .skipped(reason: "too_large") }
            return .applied(dx: dx, dy: dy, confidence: estimate.confidence)
        }
    }

    private static func pixelShift(_ grayShift: Int, grayLength: Int, frameLength: Int) -> Int {
        guard grayLength > 0 else { return 0 }
        return Int((Double(grayShift) * Double(frameLength) / Double(grayLength)).rounded())
    }

    // MARK: - Action coordinates

    /// True for actions addressed by raw screen coordinates (including every
    /// drag waypoint). Element-addressed actions resolve their target at run
    /// time and are left alone.
    public static func hasScreenCoordinates(_ action: Action) -> Bool {
        if case .point = action.target { return true }
        if !action.via.isEmpty || action.to != nil { return true }
        return false
    }

    /// Translates every screen coordinate in the action and clamps it to the
    /// frame; returns nil when the action carries no screen coordinates.
    public static func shifted(_ action: Action, dx: Int, dy: Int,
                               width: Int, height: Int) -> Action?
    {
        guard width > 0, height > 0, hasScreenCoordinates(action) else { return nil }
        func move(_ p: Point) -> Point {
            let x = min(max(p.x + dx, 0), width - 1)
            let y = min(max(p.y + dy, 0), height - 1)
            return Point(x, y)
        }
        var out = action
        if case .point(let p)? = action.target {
            out.target = .point(move(p))
        }
        if !action.via.isEmpty {
            out.via = action.via.map(move)
        }
        if let to = action.to {
            out.to = move(to)
        }
        return out
    }

    // MARK: - Internals

    private static func downsample(_ image: GrayImage) -> GrayImage? {
        let width = image.width / 2
        let height = image.height / 2
        guard width > 0, height > 0 else { return nil }
        let source = image.pixels
        let sourceWidth = image.width
        var out = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            let row0 = (y * 2) * sourceWidth
            let row1 = (y * 2 + 1) * sourceWidth
            let outRow = y * width
            for x in 0..<width {
                let x0 = x * 2
                let sum = Int(source[row0 + x0]) + Int(source[row0 + x0 + 1])
                    + Int(source[row1 + x0]) + Int(source[row1 + x0 + 1])
                out[outRow + x] = UInt8((sum + 2) / 4)
            }
        }
        return GrayImage(width: width, height: height, pixels: out)
    }

    private static func sampleStride(_ image: GrayImage, fine: Bool) -> Int {
        max(1, min(image.width, image.height) / (fine ? 200 : 32))
    }

    /// Luma standard deviation: near-uniform frames (blank pages, solid
    /// colors) have no reliable feature to align and are rejected.
    private static func textureScore(_ image: GrayImage) -> Double {
        let width = image.width, height = image.height
        guard width > 1, height > 1 else { return 0 }
        let stride = max(1, min(width, height) / 128)
        var sum = 0.0
        var sumSquares = 0.0
        var count = 0.0
        var y = 0
        while y < height {
            let row = y * width
            var x = 0
            while x < width {
                let p = Double(image.pixels[row + x])
                sum += p
                sumSquares += p * p
                count += 1
                x += stride
            }
            y += stride
        }
        guard count > 0 else { return 0 }
        let mean = sum / count
        let variance = max(0, sumSquares / count - mean * mean)
        return variance.squareRoot()
    }

    private static func overlap(old: GrayImage, dx: Int, dy: Int) -> (x0: Int, x1: Int, y0: Int, y1: Int)? {
        let width = old.width, height = old.height
        let x0 = max(0, -dx)
        let x1 = min(width, width - dx)
        let y0 = max(0, -dy)
        let y1 = min(height, height - dy)
        guard x1 > x0, y1 > y0 else { return nil }
        return (x0, x1, y0, y1)
    }

    private static func cost(_ old: GrayImage, _ new: GrayImage,
                             dx: Int, dy: Int, stride: Int) -> Double?
    {
        let width = old.width, height = old.height
        let minOverlapW = max(1, Int((Double(width) * minOverlapFraction).rounded(.up)))
        let minOverlapH = max(1, Int((Double(height) * minOverlapFraction).rounded(.up)))
        guard let box = overlap(old: old, dx: dx, dy: dy),
              box.x1 - box.x0 >= minOverlapW, box.y1 - box.y0 >= minOverlapH
        else { return nil }
        let oldPixels = old.pixels
        let newPixels = new.pixels
        var sum = 0.0
        var count = 0.0
        var y = box.y0
        while y < box.y1 {
            let oldRow = y * width
            let newRow = (y + dy) * width + dx
            var x = box.x0
            while x < box.x1 {
                let a = Int(oldPixels[oldRow + x])
                let b = Int(newPixels[newRow + x])
                sum += Double(a >= b ? a - b : b - a)
                count += 1
                x += stride
            }
            y += stride
        }
        guard count > 0 else { return nil }
        return sum / count
    }

    private static func zeroShiftCost(_ old: GrayImage, _ new: GrayImage,
                                      overlapOfDX dx: Int, dy: Int, stride: Int) -> Double?
    {
        let width = old.width
        guard let box = overlap(old: old, dx: dx, dy: dy) else { return nil }
        let oldPixels = old.pixels
        let newPixels = new.pixels
        var sum = 0.0
        var count = 0.0
        var y = box.y0
        while y < box.y1 {
            let row = y * width
            var x = box.x0
            while x < box.x1 {
                let a = Int(oldPixels[row + x])
                let b = Int(newPixels[row + x])
                sum += Double(a >= b ? a - b : b - a)
                count += 1
                x += stride
            }
            y += stride
        }
        guard count > 0 else { return nil }
        return sum / count
    }
}
