import AppKit
import CoreImage
import CoreMedia
import CoreVideo
import ImageIO
import ScreenCaptureKit
import GammaSkydiveCore

public enum CaptureError: Error, CustomStringConvertible {
    case noDisplay
    case notPermitted
    case alreadyRunning

    public var description: String {
        switch self {
        case .noDisplay: return "no capturable display"
        case .notPermitted: return "screen recording permission is required"
        case .alreadyRunning: return "capturer is already running"
        }
    }
}

/// Continuous capture of one display: change-gated by a luma grid, downscaled,
/// JPEG, session-clock timestamped, with a ring buffer and heartbeat frames.
public final class ScreenCapturer: NSObject, SCStreamOutput, SCStreamDelegate, FrameSource {
    /// Windows kept out of the capture filter (the shell excludes its own panel).
    public var excludedWindowIDs: () -> [CGWindowID] = { [] }
    private let clock: SessionClock
    private let config: Config
    private var gate: FrameGate
    private let condition = NSCondition()
    private var ring: [Frame] = []
    private var sequence: UInt32 = 0
    private var lastChangeTS: Double = 0
    private var lastEmitTS: Double = -1
    private var lastFrame: Frame?
    private var display: DisplayGeometry?
    private var stream: SCStream?
    private var heartbeat: DispatchSourceTimer?
    private var running = false
    private let queue = DispatchQueue(label: "gamma.skydive.capture")
    private let ciContext = CIContext(options: [.cacheIntermediates: false])

    public init(config: Config, clock: SessionClock) {
        self.config = config
        self.clock = clock
        gate = FrameGate(threshold: config.capture.changeThreshold)
    }

    public static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    public func start() async throws {
        guard !running else { throw CaptureError.alreadyRunning }
        guard CGPreflightScreenCaptureAccess() else { throw CaptureError.notPermitted }

        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let scDisplay = content.displays.first else { throw CaptureError.noDisplay }

        let bounds = scDisplay.frame
        let scale = bounds.width > 0 ? Double(scDisplay.width) / Double(bounds.width) : 2
        let geometry = DisplayGeometry(
            id: scDisplay.displayID,
            x: Double(bounds.minX),
            y: Double(bounds.minY),
            widthPt: Double(bounds.width),
            heightPt: Double(bounds.height),
            scale: scale
        )
        let (w, h) = Mapping.frameSize(widthPt: geometry.widthPt, heightPt: geometry.heightPt,
                                       scale: geometry.scale, maxEdge: config.capture.maxEdge)

        let configuration = SCStreamConfiguration()
        configuration.width = w
        configuration.height = h
        configuration.minimumFrameInterval = CMTime(
            value: 1, timescale: CMTimeScale(max(1, Int(config.capture.maxFPS.rounded()))))
        configuration.pixelFormat = kCVPixelFormatType_32BGRA
        configuration.showsCursor = true
        configuration.queueDepth = 3

        let excludedIDs = Set(excludedWindowIDs())
        let excludedWindows = content.windows.filter { excludedIDs.contains($0.windowID) }
        let filter = SCContentFilter(display: scDisplay, excludingWindows: excludedWindows)
        let stream = SCStream(filter: filter, configuration: configuration, delegate: self)
        try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue)

        display = geometry
        lastChangeTS = clock.now()
        try await stream.startCapture()
        self.stream = stream
        running = true
        startHeartbeat()
    }

    public func stop() {
        running = false
        heartbeat?.cancel()
        heartbeat = nil
        let current = stream
        stream = nil
        if let current { current.stopCapture { _ in } }
        condition.lock()
        ring.removeAll()
        condition.broadcast()
        condition.unlock()
    }

    public func latest(after ts: Double, waitMs: Int) -> Frame? {
        condition.lock()
        defer { condition.unlock() }
        let deadline = Date(timeIntervalSinceNow: Double(waitMs) / 1000)
        while true {
            if let frame = ring.last, frame.ts > ts { return frame }
            if Date() >= deadline { return ring.last }
            if !condition.wait(until: deadline), Date() >= deadline { return ring.last }
        }
    }

    public func markAction(at ts: Double) {}

    public func changed(since ts: Double) -> Bool {
        condition.lock()
        let last = lastChangeTS
        condition.unlock()
        return last > ts
    }

    public func quietFor(ms: Int) -> Bool {
        condition.lock()
        let changed = lastChangeTS
        condition.unlock()
        return (clock.now() - changed) * 1000 >= Double(ms)
    }

    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                       of type: SCStreamOutputType)
    {
        guard type == .screen, running, let buffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        handle(buffer)
    }

    private func handle(_ buffer: CVPixelBuffer) {
        let width = CVPixelBufferGetWidth(buffer)
        let height = CVPixelBufferGetHeight(buffer)
        guard width > 0, height > 0 else { return }

        CVPixelBufferLockBaseAddress(buffer, .readOnly)
        let base = CVPixelBufferGetBaseAddress(buffer)
        let stride = CVPixelBufferGetBytesPerRow(buffer)
        let grid = base.map { FrameGate.grid(bytes: $0, width: width, height: height, bytesPerRow: stride) }
        CVPixelBufferUnlockBaseAddress(buffer, .readOnly)
        guard let grid else { return }

        let changed = gate.feed(grid, width: width, height: height)
        let now = clock.now()
        guard changed != nil || now - lastEmitTS >= config.capture.heartbeatS else { return }

        if changed != nil {
            condition.lock()
            lastChangeTS = now
            condition.unlock()
        }
        guard let geometry = display, let jpeg = encode(buffer, display: geometry) else { return }

        sequence += 1
        let frame = Frame(
            seq: sequence,
            ts: now,
            width: width,
            height: height,
            display: geometry,
            changedRect: changed ?? [],
            heartbeat: changed == nil,
            jpeg: jpeg,
            hash: FrameHash.of(jpeg),
            cursor: cursorPoint(width: width, height: height, display: geometry)
        )
        emit(frame)
    }

    private func emit(_ frame: Frame) {
        lastEmitTS = frame.ts
        lastFrame = frame
        condition.lock()
        ring.append(frame)
        if ring.count > config.capture.ringSize {
            ring.removeFirst(ring.count - config.capture.ringSize)
        }
        condition.broadcast()
        condition.unlock()
    }

    private func startHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + config.capture.heartbeatS,
                       repeating: config.capture.heartbeatS)
        timer.setEventHandler { [weak self] in
            guard let self, self.running, let last = self.lastFrame else { return }
            let now = self.clock.now()
            guard now - self.lastEmitTS >= self.config.capture.heartbeatS else { return }
            self.sequence += 1
            self.emit(Frame(
                seq: self.sequence,
                ts: now,
                width: last.width,
                height: last.height,
                display: last.display,
                changedRect: [],
                heartbeat: true,
                jpeg: last.jpeg,
                hash: last.hash,
                cursor: last.cursor
            ))
        }
        timer.resume()
        heartbeat = timer
    }

    private func encode(_ buffer: CVPixelBuffer, display: DisplayGeometry) -> Data? {
        var image = CIImage(cvPixelBuffer: buffer)
        for rect in redactionRects(display: display, extent: image.extent) {
            image = CIImage(color: .black).cropped(to: rect).composited(over: image)
        }
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let quality = Double(config.image.quality) / 100
        let options: [CIImageRepresentationOption: Any] = [
            CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String): quality,
        ]
        return ciContext.jpegRepresentation(of: image, colorSpace: colorSpace, options: options)
    }

    /// Whole-window masks for excluded apps, in frame pixels (top-left origin
    /// converted to CoreImage's bottom-left).
    private func redactionRects(display: DisplayGeometry, extent: CGRect) -> [CGRect] {
        guard !config.redact.apps.isEmpty else { return [] }
        let excluded = Set(config.redact.apps.map { $0.lowercased() })
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements],
                                                       kCGNullWindowID) as? [[String: Any]]
        else { return [] }
        let mapping = Mapping(shotW: Int(extent.width), shotH: Int(extent.height), display: display)
        var rects: [CGRect] = []
        for window in windows {
            guard let pid = window[kCGWindowOwnerPID as String] as? pid_t,
                  let app = NSRunningApplication(processIdentifier: pid),
                  let bundle = app.bundleIdentifier?.lowercased(),
                  excluded.contains(bundle),
                  let bounds = window[kCGWindowBounds as String] as? [String: CGFloat]
            else { continue }
            let x = bounds["X"] ?? 0, y = bounds["Y"] ?? 0
            let w = bounds["Width"] ?? 0, h = bounds["Height"] ?? 0
            guard w > 1, h > 1,
                  let topLeft = mapping.toShot(Double(x), Double(y)),
                  let bottomRight = mapping.toShot(Double(x + w), Double(y + h))
            else { continue }
            let rect = CGRect(x: topLeft.x, y: topLeft.y,
                              width: max(1, bottomRight.x - topLeft.x),
                              height: max(1, bottomRight.y - topLeft.y))
            let flipped = CGRect(x: rect.minX, y: extent.height - rect.maxY,
                                 width: rect.width, height: rect.height).intersection(extent)
            if !flipped.isNull, flipped.width >= 1, flipped.height >= 1 { rects.append(flipped) }
        }
        return rects
    }

    private func cursorPoint(width: Int, height: Int, display: DisplayGeometry) -> [Int]? {
        guard let p = CGEvent(source: nil)?.location else { return nil }
        let mapping = Mapping(shotW: width, shotH: height, display: display)
        guard let shot = mapping.toShot(Double(p.x), Double(p.y)) else { return nil }
        return [shot.x, shot.y]
    }
}
