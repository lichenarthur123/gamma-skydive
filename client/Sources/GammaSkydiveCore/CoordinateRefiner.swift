import CoreGraphics
import Foundation
import ImageIO

/// Pre-execution coordinate refinement: crops a window around a pixel target
/// from the model's frame, enlarges it, and asks the model to confirm or
/// correct the original-frame coordinate. Pure helpers plus one prompt/request
/// builder and a response parser; no knowledge of any app or task.
public enum CoordinateRefiner {
    public static let defaultRadius = 240
    public static let defaultScale = 3
    public static let defaultQuality = 0.8
    public static let maxImageEdge = 1600
    public static let refineMaxTokens = 32
    public static let timeoutSeconds: Double = 4

    public static let refineEBNF = #"""
    root ::= "keep" | xy
    xy ::= [0-9]+ " " [0-9]+
    """#

    /// Geometry of the crop taken from the original frame.
    public struct CropRegion: Equatable, Sendable {
        public let originX: Int
        public let originY: Int
        /// Crop size in original frame pixels.
        public let width: Int
        public let height: Int
        /// Enlargement factor applied to the crop image.
        public let scale: Int
        public let sourceWidth: Int
        public let sourceHeight: Int

        public init(originX: Int, originY: Int, width: Int, height: Int, scale: Int,
                    sourceWidth: Int, sourceHeight: Int)
        {
            self.originX = originX
            self.originY = originY
            self.width = width
            self.height = height
            self.scale = scale
            self.sourceWidth = sourceWidth
            self.sourceHeight = sourceHeight
        }

        public var imageWidth: Int { width * scale }
        public var imageHeight: Int { height * scale }
    }

    public struct Crop: Equatable, Sendable {
        public let jpeg: Data
        public let region: CropRegion

        public init(jpeg: Data, region: CropRegion) {
            self.jpeg = jpeg
            self.region = region
        }
    }

    public enum Refinement: Equatable, Sendable {
        case keep
        case point(Point)
    }

    public enum TimeoutOutcome<T: Sendable>: Sendable {
        case value(T)
        case failed
        case timedOut
    }

    // MARK: - Action scope

    /// Pixel-addressed single-point actions refined by this version:
    /// `click`, `double`, `right` and `move` with an explicit `x y` target.
    /// `drag` endpoints are handled separately by `refinableDragEndpoints`;
    /// element-addressed actions, `scroll`, `point` and semantic verbs are
    /// left untouched.
    public static func refinablePoint(_ action: Action) -> Point? {
        switch action.verb {
        case .click, .double, .right, .move:
            if case .point(let p)? = action.target { return p }
            return nil
        default:
            return nil
        }
    }

    /// Start and end points of a pixel-addressed `drag`, including multi-point
    /// drags where intermediate `via` waypoints are left untouched.
    public static func refinableDragEndpoints(_ action: Action) -> (start: Point, end: Point)? {
        guard action.verb == .drag,
              case .point(let start)? = action.target,
              let end = action.to else { return nil }
        return (start, end)
    }

    /// Returns a copy of a pixel-addressed `drag` with only the endpoints that
    /// are non-nil replaced; `via` waypoints and all other fields are kept.
    /// Returns nil when `action` is not a pixel-addressed drag.
    public static func replacingDragEndpoints(_ action: Action,
                                              start: Point?, end: Point?) -> Action?
    {
        guard action.verb == .drag,
              case .point? = action.target,
              action.to != nil else { return nil }
        var out = action
        if let start { out.target = .point(start) }
        if let end { out.to = end }
        return out
    }

    // MARK: - Crop geometry

    /// Computes the clamped crop window around `center`. The window is
    /// `2 * radius` in each axis unless the frame is smaller, and `scale` is
    /// reduced when needed so the enlarged long edge stays within `maxEdge`.
    public static func cropRegion(width: Int, height: Int, center: Point,
                                  radius: Int, scale: Int = defaultScale,
                                  maxEdge: Int = maxImageEdge) -> CropRegion?
    {
        guard width > 0, height > 0 else { return nil }
        let r = max(1, radius)
        let cropW = min(width, 2 * r)
        let cropH = min(height, 2 * r)
        let cx = min(max(center.x, 0), width - 1)
        let cy = min(max(center.y, 0), height - 1)
        let maxOriginX = max(0, width - cropW)
        let maxOriginY = max(0, height - cropH)
        let ox = min(max(cx - r, 0), maxOriginX)
        let oy = min(max(cy - r, 0), maxOriginY)
        let requested = max(1, scale)
        let fit = max(1, maxEdge / max(cropW, cropH))
        let effective = min(requested, fit)
        return CropRegion(originX: ox, originY: oy, width: cropW, height: cropH,
                          scale: effective, sourceWidth: width, sourceHeight: height)
    }

    /// Crops the window around `center`, scales it up nearest-quality with
    /// CoreGraphics, and re-encodes it as JPEG. Returns nil when the image
    /// cannot be decoded or encoded.
    public static func crop(jpeg: Data, center: Point, radius: Int,
                            scale: Int = defaultScale,
                            quality: Double = defaultQuality,
                            maxEdge: Int = maxImageEdge) -> Crop?
    {
        guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        let sourceWidth = image.width
        let sourceHeight = image.height
        guard let region = cropRegion(width: sourceWidth, height: sourceHeight,
                                      center: center, radius: radius,
                                      scale: scale, maxEdge: maxEdge)
        else { return nil }
        let outWidth = region.imageWidth
        let outHeight = region.imageHeight
        guard outWidth > 0, outHeight > 0,
              let context = CGContext(data: nil, width: outWidth, height: outHeight,
                                      bitsPerComponent: 8, bytesPerRow: outWidth * 4,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return nil }
        context.interpolationQuality = .high
        let s = CGFloat(region.scale)
        let originX = -CGFloat(region.originX) * s
        let originY = -CGFloat(sourceHeight - region.originY - region.height) * s
        context.draw(image, in: CGRect(x: originX, y: originY,
                                       width: CGFloat(sourceWidth) * s,
                                       height: CGFloat(sourceHeight) * s))
        guard let cropped = context.makeImage() else { return nil }
        let output = CFDataCreateMutable(nil, 0)!
        guard let destination = CGImageDestinationCreateWithData(
            output, "public.jpeg" as CFString, 1, nil
        ) else { return nil }
        let properties = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, cropped, properties)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return Crop(jpeg: output as Data, region: region)
    }

    // MARK: - Coordinates and parsing

    /// Maps a pixel position in the enlarged crop image back to the original
    /// frame. Coordinates are floored and clamped to the original frame.
    public static func cropToOriginal(_ local: Point, region: CropRegion) -> Point {
        let scale = max(1, region.scale)
        let x = region.originX + local.x / scale
        let y = region.originY + local.y / scale
        return clamped(Point(x, y), width: region.sourceWidth, height: region.sourceHeight)
    }

    public static func clamped(_ point: Point, width: Int, height: Int) -> Point {
        guard width > 0, height > 0 else { return point }
        return Point(min(max(point.x, 0), width - 1),
                     min(max(point.y, 0), height - 1))
    }

    /// Parses `keep` or two integers in original frame coordinates (as the
    /// prompt requests), clamping the result to the source frame. Any other
    /// response returns nil so the caller falls back to the original point.
    public static func parse(_ text: String?, region: CropRegion) -> Refinement? {
        guard let text else { return nil }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return nil }
        if tokens.count == 1, tokens[0].lowercased() == "keep" {
            return .keep
        }
        guard tokens.count == 2,
              let x = Int(tokens[0]), let y = Int(tokens[1])
        else { return nil }
        return .point(clamped(Point(x, y), width: region.sourceWidth, height: region.sourceHeight))
    }

    /// Parses two integers given in enlarged crop-image pixels, converts them
    /// to original frame coordinates and clamps to the frame. `keep` passes
    /// through unchanged.
    public static func parseCropLocal(_ text: String?, region: CropRegion) -> Refinement? {
        guard let text else { return nil }
        let tokens = text.split(whereSeparator: { $0.isWhitespace })
        guard !tokens.isEmpty else { return nil }
        if tokens.count == 1, tokens[0].lowercased() == "keep" {
            return .keep
        }
        guard tokens.count == 2,
              let x = Int(tokens[0]), let y = Int(tokens[1])
        else { return nil }
        return .point(cropToOriginal(Point(x, y), region: region))
    }

    // MARK: - Prompt and request

    public static let refineSystem = """
    你在核对桌面截图的像素坐标。下面附带原截图以当前拟操作点为中心的局部放大图，并说明放大倍数与放大图左上角对应的原图坐标。请根据放大图判断当前坐标是否落在目标控件或目标位置上：已经准确时只输出 keep；需要修正时按放大图测量并输出修正后的原图坐标（原图左上角为 (0,0)，单位为像素）。只输出一行：数字 空格 数字，或输出 keep。
    """

    public static func refineUserText(task: String, point: Point, verb: String,
                                      region: CropRegion) -> String
    {
        """
        目标是：\(task)
        下面是原截图以 (\(point.x),\(point.y)) 为中心的局部放大图，放大 \(region.scale) 倍，左上角对应原图 (\(region.originX), \(region.originY))；放大图尺寸 \(region.imageWidth)×\(region.imageHeight) 像素，对应原图 \(region.width)×\(region.height) 像素区域。
        当前拟执行 \(verb) 的坐标为 (\(point.x), \(point.y))。
        请只输出修正后的原图坐标 x y，或输出 keep 表示无需修正。
        """
    }

    public static func refineRequest(task: String, point: Point, verb: String,
                                     cropJPEG: Data, region: CropRegion,
                                     maxTokens: Int = refineMaxTokens) -> ChatRequest
    {
        ChatRequest(
            messages: [
                .system(refineSystem),
                .user(text: refineUserText(task: task, point: point, verb: verb, region: region),
                      images: [cropJPEG]),
            ],
            temperature: 0,
            maxTokens: maxTokens,
            chatTemplateKwargs: ChatTemplateKwargs(enableThinking: false),
            guidedGrammar: refineEBNF
        )
    }

    // MARK: - Timeout helper

    /// Runs `operation` with a wall-clock deadline. Returns `.timedOut` and
    /// cancels the operation task when the deadline passes first; a thrown
    /// error maps to `.failed`.
    public static func withTimeout<T: Sendable>(
        seconds: Double,
        operation: @escaping @Sendable () async throws -> T
    ) async -> TimeoutOutcome<T>
    {
        await withCheckedContinuation { continuation in
            let box = TimeoutRaceBox<T>(continuation: continuation)
            let work = Task {
                do {
                    let value = try await operation()
                    box.finish(.value(value))
                } catch {
                    box.finish(.failed)
                }
            }
            let timer = Task {
                do {
                    try await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                } catch {
                    return
                }
                box.finish(.timedOut)
            }
            box.set(work: work, timer: timer)
        }
    }

    private final class TimeoutRaceBox<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var finished = false
        private var work: Task<Void, Never>?
        private var timer: Task<Void, Never>?
        private var continuation: CheckedContinuation<TimeoutOutcome<T>, Never>?

        init(continuation: CheckedContinuation<TimeoutOutcome<T>, Never>) {
            self.continuation = continuation
        }

        func set(work: Task<Void, Never>, timer: Task<Void, Never>) {
            lock.lock()
            let alreadyFinished = finished
            if !alreadyFinished {
                self.work = work
                self.timer = timer
            }
            lock.unlock()
            if alreadyFinished {
                work.cancel()
                timer.cancel()
            }
        }

        func finish(_ outcome: TimeoutOutcome<T>) {
            lock.lock()
            guard !finished else {
                lock.unlock()
                return
            }
            finished = true
            let work = self.work
            let timer = self.timer
            self.work = nil
            self.timer = nil
            let continuation = self.continuation
            self.continuation = nil
            lock.unlock()
            switch outcome {
            case .value:
                break
            case .failed, .timedOut:
                work?.cancel()
            }
            timer?.cancel()
            continuation?.resume(returning: outcome)
        }
    }
}
