import CoreGraphics
import Foundation
import ImageIO

/// Compares two consecutive model frames and reports the screen regions that
/// changed between them, in the current frame's screenshot pixel coordinates.
/// Pure image math on downscaled grayscale bitmaps; no knowledge of any app,
/// page or task.
public enum FrameDiff {
    public static let defaultMaxEdge = 160
    public static let defaultGrid = 8
    public static let defaultThreshold: Double = 12
    public static let defaultMaxRegions = 3

    public struct Region: Equatable, Sendable {
        /// Bounding box in current-frame screenshot pixels (top-left origin).
        public let x: Int
        public let y: Int
        public let width: Int
        public let height: Int
        /// Number of changed grid cells inside the region.
        public let cellCount: Int
        /// Mean absolute pixel difference (0–255) averaged over changed cells.
        public let meanDiff: Double

        public init(x: Int, y: Int, width: Int, height: Int, cellCount: Int, meanDiff: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.cellCount = cellCount
            self.meanDiff = meanDiff
        }
    }

    public struct Observation: Equatable, Sendable {
        public let regions: [Region]
        public let text: String

        public init(regions: [Region], text: String) {
            self.regions = regions
            self.text = text
        }
    }

    /// Decodes both JPEGs to grayscale thumbnails (longest side `maxEdge`),
    /// marks grid cells whose mean absolute difference exceeds `threshold`
    /// (0–255), clusters adjacent changed cells into 8-connected regions and
    /// maps the largest at most `maxRegions` back to `frameWidth` ×
    /// `frameHeight` pixel coordinates. Returns nil when either frame is
    /// missing, undecodable or the frame geometry is invalid.
    public static func compare(oldJPEG: Data?, newJPEG: Data,
                               frameWidth: Int, frameHeight: Int,
                               maxEdge: Int = defaultMaxEdge,
                               grid: Int = defaultGrid,
                               threshold: Double = defaultThreshold,
                               maxRegions: Int = defaultMaxRegions) -> Observation?
    {
        guard let oldJPEG, frameWidth > 0, frameHeight > 0,
              maxEdge > 0, grid > 0, maxRegions >= 0
        else { return nil }
        guard let oldThumb = thumbnail(oldJPEG, maxEdge: maxEdge),
              let newThumb = thumbnail(newJPEG, maxEdge: maxEdge)
        else { return nil }
        let width = newThumb.width
        let height = newThumb.height
        guard width > 0, height > 0,
              let oldPixels = grayPixels(oldThumb, width: width, height: height),
              let newPixels = grayPixels(newThumb, width: width, height: height)
        else { return nil }

        let cols = (width + grid - 1) / grid
        let rows = (height + grid - 1) / grid
        guard cols > 0, rows > 0 else { return nil }
        let thresholdValue = min(255, max(0, threshold))

        var changed = [Bool](repeating: false, count: cols * rows)
        var cellDiff = [Double](repeating: 0, count: cols * rows)
        for row in 0..<rows {
            let y0 = row * grid
            let y1 = min(height, y0 + grid)
            for col in 0..<cols {
                let x0 = col * grid
                let x1 = min(width, x0 + grid)
                var sum = 0
                var count = 0
                for y in y0..<y1 {
                    let base = y * width
                    for x in x0..<x1 {
                        sum += abs(Int(newPixels[base + x]) - Int(oldPixels[base + x]))
                        count += 1
                    }
                }
                guard count > 0 else { continue }
                let mean = Double(sum) / Double(count)
                let index = row * cols + col
                cellDiff[index] = mean
                changed[index] = mean > thresholdValue
            }
        }

        var visited = [Bool](repeating: false, count: cols * rows)
        var regions: [Region] = []
        for row in 0..<rows {
            for col in 0..<cols {
                let start = row * cols + col
                guard changed[start], !visited[start] else { continue }
                visited[start] = true
                var queue: [(Int, Int)] = [(row, col)]
                var head = 0
                var minRow = row, maxRow = row, minCol = col, maxCol = col
                var cellCount = 0
                var diffSum = 0.0
                while head < queue.count {
                    let (r, c) = queue[head]
                    head += 1
                    cellCount += 1
                    diffSum += cellDiff[r * cols + c]
                    minRow = min(minRow, r); maxRow = max(maxRow, r)
                    minCol = min(minCol, c); maxCol = max(maxCol, c)
                    for dr in -1...1 {
                        for dc in -1...1 {
                            guard dr != 0 || dc != 0 else { continue }
                            let nr = r + dr, nc = c + dc
                            guard nr >= 0, nr < rows, nc >= 0, nc < cols else { continue }
                            let ni = nr * cols + nc
                            guard changed[ni], !visited[ni] else { continue }
                            visited[ni] = true
                            queue.append((nr, nc))
                        }
                    }
                }
                let box = mapBox(minRow: minRow, maxRow: maxRow, minCol: minCol, maxCol: maxCol,
                                 grid: grid, width: width, height: height,
                                 frameWidth: frameWidth, frameHeight: frameHeight)
                regions.append(Region(x: box.x, y: box.y, width: box.width, height: box.height,
                                      cellCount: cellCount, meanDiff: diffSum / Double(cellCount)))
            }
        }

        regions.sort { a, b in
            if a.cellCount != b.cellCount { return a.cellCount > b.cellCount }
            if a.meanDiff != b.meanDiff { return a.meanDiff > b.meanDiff }
            if a.y != b.y { return a.y < b.y }
            return a.x < b.x
        }
        if regions.count > maxRegions { regions = Array(regions.prefix(maxRegions)) }
        return Observation(regions: regions, text: describe(regions))
    }

    public static func describe(_ regions: [Region]) -> String {
        guard !regions.isEmpty else { return "与上一帧相比，画面基本无变化" }
        let parts = regions.enumerated().map { index, r in
            "\(index + 1)) x=\(r.x) y=\(r.y) w=\(r.width) h=\(r.height)"
        }
        return "与上一帧相比，画面变化区域：" + parts.joined(separator: "；")
    }

    // MARK: - Image decoding

    private static func thumbnail(_ jpeg: Data, maxEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    private static func grayPixels(_ image: CGImage, width: Int, height: Int) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: width, height: height,
                                      bitsPerComponent: 8, bytesPerRow: width,
                                      space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue)
        else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        guard let data = context.data else { return nil }
        let buffer = Data(bytes: data, count: width * height)
        return [UInt8](buffer)
    }

    private static func mapBox(minRow: Int, maxRow: Int, minCol: Int, maxCol: Int,
                               grid: Int, width: Int, height: Int,
                               frameWidth: Int, frameHeight: Int) -> (x: Int, y: Int, width: Int, height: Int)
    {
        let scaleX = Double(frameWidth) / Double(width)
        let scaleY = Double(frameHeight) / Double(height)
        let sx0 = min(width, minCol * grid)
        let sx1 = min(width, (maxCol + 1) * grid)
        let sy0 = min(height, minRow * grid)
        let sy1 = min(height, (maxRow + 1) * grid)
        let x = min(frameWidth - 1, max(0, Int((Double(sx0) * scaleX).rounded())))
        let y = min(frameHeight - 1, max(0, Int((Double(sy0) * scaleY).rounded())))
        let x2 = min(frameWidth, max(x + 1, Int((Double(sx1) * scaleX).rounded())))
        let y2 = min(frameHeight, max(y + 1, Int((Double(sy1) * scaleY).rounded())))
        return (x, y, max(1, x2 - x), max(1, y2 - y))
    }
}
