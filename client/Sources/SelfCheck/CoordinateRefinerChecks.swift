import CoreGraphics
import Foundation
import GammaSkydiveCore
import ImageIO

private func coordinateTestJPEG(width: Int, height: Int) -> Data? {
    guard let context = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    let halfW = CGFloat(width) / 2
    let halfH = CGFloat(height) / 2
    context.setFillColor(CGColor(red: 0.85, green: 0.2, blue: 0.2, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: halfW, height: halfH))
    context.setFillColor(CGColor(red: 0.2, green: 0.75, blue: 0.25, alpha: 1))
    context.fill(CGRect(x: halfW, y: 0, width: halfW, height: halfH))
    context.setFillColor(CGColor(red: 0.2, green: 0.35, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: 0, y: halfH, width: halfW, height: halfH))
    context.setFillColor(CGColor(red: 0.95, green: 0.95, blue: 0.9, alpha: 1))
    context.fill(CGRect(x: halfW, y: halfH, width: halfW, height: halfH))
    context.setStrokeColor(CGColor(red: 0.1, green: 0.1, blue: 0.1, alpha: 0.8))
    context.setLineWidth(2)
    for x in stride(from: 0, through: width, by: 40) {
        context.move(to: CGPoint(x: x, y: 0))
        context.addLine(to: CGPoint(x: x, y: height))
    }
    for y in stride(from: 0, through: height, by: 40) {
        context.move(to: CGPoint(x: 0, y: y))
        context.addLine(to: CGPoint(x: width, y: y))
    }
    context.strokePath()
    guard let image = context.makeImage() else { return nil }
    let output = CFDataCreateMutable(nil, 0)!
    guard let destination = CGImageDestinationCreateWithData(
        output, "public.jpeg" as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image,
                               [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
}

private func coordinateJPEGSize(_ data: Data) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    return (image.width, image.height)
}

func coordinateRefinerChecks() async {
    // Config defaults, decoding and validation.
    let cfg = Config()
    check.expectEqual(cfg.loop.coordinateRefinement, false, "coordinate refinement default off")
    check.expectEqual(cfg.loop.coordinateRefinementRadius, 240, "coordinate refinement radius default")
    check.expectNoThrowCoord(try cfg.validate(), "coordinate refinement defaults validate")

    if let parsed = try? Config.decode(Data(#"{"loop":{"drift_compensation":true}}"#.utf8)) {
        check.expectEqual(parsed.loop.coordinateRefinement, false,
                          "old loop config keeps coordinate refinement off")
        check.expectEqual(parsed.loop.coordinateRefinementRadius, 240,
                          "old loop config keeps coordinate refinement radius default")
    } else {
        check.expect(false, "old loop config rejected")
    }
    if let parsed = try? Config.decode(Data(
        #"{"loop":{"coordinate_refinement":true,"coordinate_refinement_radius":100}}"#.utf8))
    {
        check.expectEqual(parsed.loop.coordinateRefinement, true, "coordinate refinement override on")
        check.expectEqual(parsed.loop.coordinateRefinementRadius, 100, "coordinate refinement radius low bound")
        check.expectEqual(parsed.loop.maxSteps, 40, "coordinate refinement keeps loop defaults")
    } else {
        check.expect(false, "coordinate refinement config rejected")
    }
    if let parsed = try? Config.decode(Data(
        #"{"loop":{"coordinate_refinement_radius":600}}"#.utf8))
    {
        check.expectEqual(parsed.loop.coordinateRefinementRadius, 600, "coordinate refinement radius high bound")
    } else {
        check.expect(false, "coordinate refinement radius 600 rejected")
    }
    if let error = check.expectThrows("coordinate refinement radius too low", {
        try Config.decode(Data(#"{"loop":{"coordinate_refinement_radius":99}}"#.utf8))
    }) {
        check.expectEqual(error as? ConfigError,
                          ConfigError.invalidValue("loop.coordinate_refinement_radius"),
                          "coordinate refinement radius low error")
    }
    if let error = check.expectThrows("coordinate refinement radius too high", {
        try Config.decode(Data(#"{"loop":{"coordinate_refinement_radius":601}}"#.utf8))
    }) {
        check.expectEqual(error as? ConfigError,
                          ConfigError.invalidValue("loop.coordinate_refinement_radius"),
                          "coordinate refinement radius high error")
    }
    if let error = check.expectThrows("coordinate refinement invalid bool", {
        try Config.decode(Data(#"{"loop":{"coordinate_refinement":"yes"}}"#.utf8))
    }) {
        check.expect(error is ConfigError, "coordinate refinement invalid bool error")
    }

    // Crop geometry: center window, edge clamping, small frames and scale cap.
    if let centered = CoordinateRefiner.cropRegion(width: 1280, height: 800, center: Point(640, 400),
                                                    radius: 240)
    {
        check.expectEqual(centered.originX, 400, "crop centered origin x")
        check.expectEqual(centered.originY, 160, "crop centered origin y")
        check.expectEqual(centered.width, 480, "crop centered width")
        check.expectEqual(centered.height, 480, "crop centered height")
        check.expectEqual(centered.scale, 3, "crop centered scale")
        check.expectEqual(centered.imageWidth, 1440, "crop centered image width")
        check.expectEqual(centered.imageHeight, 1440, "crop centered image height")
    } else {
        check.expect(false, "crop centered region nil")
    }
    if let topLeft = CoordinateRefiner.cropRegion(width: 1280, height: 800, center: Point(20, 30),
                                                   radius: 240)
    {
        check.expectEqual(topLeft.originX, 0, "crop top-left clamps x")
        check.expectEqual(topLeft.originY, 0, "crop top-left clamps y")
        check.expectEqual(topLeft.width, 480, "crop top-left keeps width")
        check.expectEqual(topLeft.height, 480, "crop top-left keeps height")
    } else {
        check.expect(false, "crop top-left region nil")
    }
    if let bottomRight = CoordinateRefiner.cropRegion(width: 1280, height: 800, center: Point(1270, 790),
                                                       radius: 240)
    {
        check.expectEqual(bottomRight.originX, 800, "crop bottom-right clamps x")
        check.expectEqual(bottomRight.originY, 320, "crop bottom-right clamps y")
        check.expectEqual(bottomRight.originX + bottomRight.width, 1280, "crop bottom-right fits width")
        check.expectEqual(bottomRight.originY + bottomRight.height, 800, "crop bottom-right fits height")
    } else {
        check.expect(false, "crop bottom-right region nil")
    }
    if let small = CoordinateRefiner.cropRegion(width: 100, height: 80, center: Point(50, 40),
                                                 radius: 240, scale: 3)
    {
        check.expectEqual(small.originX, 0, "crop small origin x")
        check.expectEqual(small.originY, 0, "crop small origin y")
        check.expectEqual(small.width, 100, "crop small width")
        check.expectEqual(small.height, 80, "crop small height")
        check.expectEqual(small.scale, 3, "crop small keeps requested scale")
    } else {
        check.expect(false, "crop small region nil")
    }
    if let big = CoordinateRefiner.cropRegion(width: 1600, height: 1200, center: Point(800, 600),
                                               radius: 600, scale: 3)
    {
        check.expectEqual(big.width, 1200, "crop large radius width")
        check.expectEqual(big.scale, 1, "crop large radius caps scale to server limit")
        check.expectEqual(big.imageWidth, 1200, "crop large radius image width")
    } else {
        check.expect(false, "crop large radius region nil")
    }
    check.expectNil(CoordinateRefiner.cropRegion(width: 0, height: 100, center: Point(0, 0), radius: 240),
                    "crop zero width nil")
    if let clampedCenter = CoordinateRefiner.cropRegion(width: 640, height: 800, center: Point(-50, 999),
                                                         radius: 240)
    {
        check.expectEqual(clampedCenter.originX, 0, "crop clamps out-of-frame center x")
        check.expectEqual(clampedCenter.originY, 320, "crop clamps out-of-frame center y")
    } else {
        check.expect(false, "crop out-of-frame center region nil")
    }

    // Crop JPEG: output dimensions follow region and content differs by corner.
    if let topJPEG = coordinateTestJPEG(width: 800, height: 600),
       let bottomJPEG = coordinateTestJPEG(width: 800, height: 600)
    {
        if let crop = CoordinateRefiner.crop(jpeg: topJPEG, center: Point(400, 300), radius: 240) {
            check.expectEqual(crop.region.originX, 160, "crop jpeg center origin x")
            check.expectEqual(crop.region.originY, 60, "crop jpeg center origin y")
            check.expectEqual(crop.region.width, 480, "crop jpeg region width")
            check.expectEqual(crop.region.height, 480, "crop jpeg region height")
            check.expectEqual(crop.region.scale, 3, "crop jpeg region scale")
            if let size = coordinateJPEGSize(crop.jpeg) {
                check.expectEqual(size.width, 1440, "crop jpeg output width")
                check.expectEqual(size.height, 1440, "crop jpeg output height")
            } else {
                check.expect(false, "crop jpeg output decodable")
            }
        } else {
            check.expect(false, "crop jpeg center failed")
        }
        if let corner = CoordinateRefiner.crop(jpeg: topJPEG, center: Point(5, 5), radius: 240),
           let other = CoordinateRefiner.crop(jpeg: bottomJPEG, center: Point(790, 590), radius: 240)
        {
            check.expectEqual(corner.region.originX, 0, "crop jpeg top-left origin x")
            check.expectEqual(corner.region.originY, 0, "crop jpeg top-left origin y")
            check.expect(corner.jpeg != other.jpeg, "crop jpeg differs by region")
            if let size = corner.jpeg.isEmpty ? nil : coordinateJPEGSize(corner.jpeg) {
                check.expectEqual(size.width, 1440, "crop jpeg corner width")
                check.expectEqual(size.height, 1440, "crop jpeg corner height")
            } else {
                check.expect(false, "crop jpeg corner decodable")
            }
        } else {
            check.expect(false, "crop jpeg corner failed")
        }
        if let smallCrop = CoordinateRefiner.crop(jpeg: topJPEG, center: Point(400, 300),
                                                   radius: 240, maxEdge: 480)
        {
            check.expectEqual(smallCrop.region.scale, 1, "crop jpeg maxEdge caps scale")
            if let size = coordinateJPEGSize(smallCrop.jpeg) {
                check.expectEqual(size.width, 480, "crop jpeg capped width")
                check.expectEqual(size.height, 480, "crop jpeg capped height")
            } else {
                check.expect(false, "crop jpeg capped decodable")
            }
        } else {
            check.expect(false, "crop jpeg maxEdge failed")
        }
    } else {
        check.expect(false, "coordinate test jpeg generation failed")
    }
    check.expectNil(CoordinateRefiner.crop(jpeg: Data([0xFF, 0xD8, 0x00]), center: Point(10, 10),
                                           radius: 240),
                    "crop invalid jpeg rejected")

    // Coordinate conversion and parse fallbacks.
    let region = CoordinateRefiner.CropRegion(originX: 100, originY: 50, width: 480, height: 480,
                                              scale: 3, sourceWidth: 1280, sourceHeight: 800)
    check.expectEqual(CoordinateRefiner.cropToOriginal(Point(0, 0), region: region),
                      Point(100, 50), "crop local origin maps to original origin")
    check.expectEqual(CoordinateRefiner.cropToOriginal(Point(6, 9), region: region),
                      Point(102, 53), "crop local maps with scale")
    check.expectEqual(CoordinateRefiner.cropToOriginal(Point(99999, 99999), region: region),
                      Point(1279, 799), "crop local clamps to frame max")
    check.expectEqual(CoordinateRefiner.cropToOriginal(Point(-30, -30), region: region),
                      Point(90, 40), "crop local negative stays relative to region")
    check.expectEqual(CoordinateRefiner.clamped(Point(-5, 9999), width: 1280, height: 800),
                      Point(0, 799), "coordinate clamp bounds")
    check.expectEqual(CoordinateRefiner.parse("keep", region: region), .keep, "parse keep")
    check.expectEqual(CoordinateRefiner.parse("  KEEP \n", region: region), .keep, "parse keep case")
    check.expectEqual(CoordinateRefiner.parse("320 210", region: region),
                      .point(Point(320, 210)), "parse coordinates")
    check.expectEqual(CoordinateRefiner.parse(" -10 9999\n", region: region),
                      .point(Point(0, 799)), "parse coordinates clamped")
    check.expectEqual(CoordinateRefiner.parse("min 320 210", region: region), nil, "parse rejection text nil")
    check.expectNil(CoordinateRefiner.parse("", region: region), "parse empty nil")
    check.expectNil(CoordinateRefiner.parse("   \n ", region: region), "parse blank nil")
    check.expectNil(CoordinateRefiner.parse(nil, region: region), "parse nil response")
    check.expectNil(CoordinateRefiner.parse("12", region: region), "parse single number nil")
    check.expectNil(CoordinateRefiner.parse("12 34 56", region: region), "parse three numbers nil")
    check.expectNil(CoordinateRefiner.parse("12 abc", region: region), "parse non-integer nil")
    check.expectNil(CoordinateRefiner.parse("keep extra", region: region), "parse keep with extra token nil")
    check.expectEqual(CoordinateRefiner.parseCropLocal("6 9", region: region),
                      .point(Point(102, 53)), "parse crop local converts to original")
    check.expectEqual(CoordinateRefiner.parseCropLocal("999999 999999", region: region),
                      .point(Point(1279, 799)), "parse crop local clamps to frame")
    check.expectEqual(CoordinateRefiner.parseCropLocal("keep", region: region), .keep,
                      "parse crop local keep")

    // Refinable action scope.
    let refinableLines = ["click 10 20", "double 10 20", "right 10 20", "move 10 20"]
    for line in refinableLines {
        if case .success(let action) = LineParser.parse(line) {
            check.expectEqual(CoordinateRefiner.refinablePoint(action), Point(10, 20),
                              "refinable point for \(line)")
        } else {
            check.expect(false, "refinable line parse failed: \(line)")
        }
    }
    for line in ["click #1", "drag 10 20 30 40", "scroll 10 20 300",
                 "point 10 20", "press enter", "focus #1", "wait 100"] {
        if case .success(let action) = LineParser.parse(line) {
            check.expectNil(CoordinateRefiner.refinablePoint(action),
                            "not refinable: \(line)")
        } else {
            check.expect(false, "non-refinable line parse failed: \(line)")
        }
    }

    // Drag endpoints: first and last point; via waypoints stay untouched.
    if case .success(let drag) = LineParser.parse("drag 100 200 300 400"),
       let endpoints = CoordinateRefiner.refinableDragEndpoints(drag)
    {
        check.expectEqual(endpoints.start, Point(100, 200), "drag start endpoint")
        check.expectEqual(endpoints.end, Point(300, 400), "drag end endpoint")
    } else {
        check.expect(false, "drag endpoints for two-point drag")
    }
    if case .success(let curved) = LineParser.parse("drag 10 20 30 40 50 60"),
       let endpoints = CoordinateRefiner.refinableDragEndpoints(curved)
    {
        check.expectEqual(endpoints.start, Point(10, 20), "multi-point drag start endpoint")
        check.expectEqual(endpoints.end, Point(50, 60), "multi-point drag end endpoint")
        check.expectEqual(curved.via, [Point(30, 40)], "multi-point drag keeps via")
        if let replaced = CoordinateRefiner.replacingDragEndpoints(
            curved, start: Point(11, 21), end: Point(51, 61))
        {
            check.expectEqual(replaced.line, "drag 11 21 30 40 51 61",
                              "multi-point drag replaces only endpoints")
            check.expectEqual(replaced.via, [Point(30, 40)], "drag replacement keeps via")
        } else {
            check.expect(false, "multi-point drag replacement")
        }
    } else {
        check.expect(false, "drag endpoints for multi-point drag")
    }
    if case .success(let drag) = LineParser.parse("drag 100 200 300 400") {
        if let startOnly = CoordinateRefiner.replacingDragEndpoints(
            drag, start: Point(110, 210), end: nil)
        {
            check.expectEqual(startOnly.line, "drag 110 210 300 400",
                              "drag replacement start only")
        } else {
            check.expect(false, "drag replacement start only nil")
        }
        if let endOnly = CoordinateRefiner.replacingDragEndpoints(
            drag, start: nil, end: Point(290, 390))
        {
            check.expectEqual(endOnly.line, "drag 100 200 290 390",
                              "drag replacement end only")
        } else {
            check.expect(false, "drag replacement end only nil")
        }
        if let untouched = CoordinateRefiner.replacingDragEndpoints(drag, start: nil, end: nil) {
            check.expectEqual(untouched.line, "drag 100 200 300 400",
                              "drag replacement keeps original when nil")
        } else {
            check.expect(false, "drag replacement nil endpoints")
        }
    }
    for line in ["click 10 20", "click #1", "scroll 10 20 300", "press enter", "point 10 20"] {
        if case .success(let action) = LineParser.parse(line) {
            check.expectNil(CoordinateRefiner.refinableDragEndpoints(action),
                            "drag endpoints not refinable: \(line)")
            check.expectNil(CoordinateRefiner.replacingDragEndpoints(
                action, start: Point(1, 2), end: Point(3, 4)),
                "drag replacement rejects: \(line)")
        } else {
            check.expect(false, "non-drag line parse failed: \(line)")
        }
    }
    let elementDrag = Action(verb: .drag, target: .element(1), to: Point(30, 40))
    check.expectNil(CoordinateRefiner.refinableDragEndpoints(elementDrag),
                    "element-added drag not refinable")
    check.expectNil(CoordinateRefiner.replacingDragEndpoints(
        elementDrag, start: Point(1, 2), end: Point(3, 4)),
        "element-added drag replacement rejected")

    // Prompt wording and request shape.
    let task = "把周报第三段数字改成 42"
    let userText = CoordinateRefiner.refineUserText(task: task, point: Point(320, 210),
                                                    verb: "click", region: region)
    check.expect(userText.contains("目标是：\(task)"), "refine text carries task")
    check.expect(userText.contains("局部放大图"), "refine text mentions crop enlargement")
    check.expect(userText.contains("放大 3 倍"), "refine text carries scale")
    check.expect(userText.contains("左上角对应原图 (100, 50)"), "refine text carries crop origin")
    check.expect(userText.contains("(320, 210)"), "refine text carries target point")
    check.expect(userText.contains("请只输出修正后的原图坐标 x y，或输出 keep"),
                 "refine text asks for coordinate or keep")
    let forbidden = ["雪地", "落水", "企鹅", "墨水", "画布", "拱形桥", "桥", "缺口", "鱼", "小鱼"]
    for word in forbidden {
        check.expect(!CoordinateRefiner.refineSystem.contains(word),
                     "refine system avoids case word: \(word)")
        check.expect(!userText.contains(word), "refine user text avoids case word: \(word)")
    }
    let sampleJPEG = coordinateTestJPEG(width: 100, height: 80) ?? Data([0xFF, 0xD8, 0xFF, 0xD9])
    let refineRequest = CoordinateRefiner.refineRequest(task: task, point: Point(320, 210),
                                                        verb: "click", cropJPEG: sampleJPEG,
                                                        region: region)
    check.expectEqual(refineRequest.temperature, 0, "refine request temperature")
    check.expectEqual(refineRequest.maxTokens, 32, "refine request max_tokens")
    check.expectNil(refineRequest.stream, "refine request non-streaming")
    check.expectNil(refineRequest.topP, "refine request no top_p")
    check.expectEqual(refineRequest.chatTemplateKwargs, ChatTemplateKwargs(enableThinking: false),
                      "refine request thinking disabled")
    check.expectEqual(refineRequest.guidedGrammar, CoordinateRefiner.refineEBNF, "refine request grammar")
    check.expect(CoordinateRefiner.refineEBNF.contains("\"keep\""), "refine grammar allows keep")
    check.expectEqual(refineRequest.messages.count, 2, "refine request messages")
    check.expectEqual(refineRequest.messages.first?.role, "system", "refine request system role")
    check.expectEqual(refineRequest.messages.last?.role, "user", "refine request user role")
    if case .parts(let parts)? = refineRequest.messages.last?.content {
        check.expectEqual(parts.count, 2, "refine request parts")
        check.expect(parts.first?.text?.contains("目标是：\(task)") == true, "refine request text")
        check.expectEqual(parts.last?.imageURL?.url,
                          "data:image/jpeg;base64,\(sampleJPEG.base64EncodedString())",
                          "refine request crop image")
    } else {
        check.expect(false, "refine request content not parts")
    }

    // Timeout helper: value, thrown error and deadline.
    let fast: CoordinateRefiner.TimeoutOutcome<Int> = await CoordinateRefiner.withTimeout(seconds: 1) {
        return 42
    }
    if case .value(let value) = fast {
        check.expectEqual(value, 42, "timeout helper returns value")
    } else {
        check.expect(false, "timeout helper fast outcome")
    }
    let failed: CoordinateRefiner.TimeoutOutcome<Int> = await CoordinateRefiner.withTimeout(seconds: 1) {
        throw InferenceError(status: 500, code: "boom", message: "boom")
    }
    if case .failed = failed {
        check.expect(true, "timeout helper maps error to failed")
    } else {
        check.expect(false, "timeout helper error outcome")
    }
    let started = Date()
    let timedOut: CoordinateRefiner.TimeoutOutcome<Int> = await CoordinateRefiner.withTimeout(seconds: 0.05) {
        try await Task.sleep(nanoseconds: 2_000_000_000)
        return 7
    }
    if case .timedOut = timedOut {
        check.expect(true, "timeout helper times out")
    } else {
        check.expect(false, "timeout helper timeout outcome")
    }
    check.expect(Date().timeIntervalSince(started) < 1.0, "timeout helper does not wait for slow operation")

    await coordinateRefinementLoopChecks()
}

private final class CoordinateFakeSource: FrameSource {
    var frame: Frame
    var changedSince = true

    init(frame: Frame) { self.frame = frame }

    func latest(after ts: Double, waitMs: Int) -> Frame? { frame }
    func changed(since ts: Double) -> Bool { changedSince }
    func markAction(at ts: Double) {}
    func quietFor(ms: Int) -> Bool { true }
    func stop() {}
}

private final class CoordinateFakeElements: ElementSource {
    let table: ElementTable
    init(_ table: ElementTable) { self.table = table }
    func build(frame: Frame) -> ElementTable { table }
}

private final class CoordinateFakeTransport: ModelTransport {
    private let lock = NSLock()
    private let script: [CompletionEvent]
    private var streamCalls = 0
    private var streamRequests: [ChatRequest] = []
    private var completeRequestsStorage: [ChatRequest] = []
    private var cancelledStorage = false
    var completeResult = CompletionResult(text: "keep")
    var completeHandler: ((ChatRequest) -> CompletionResult)?
    var completeError: Error?

    init(_ script: [CompletionEvent]) { self.script = script }

    var requests: [ChatRequest] {
        lock.lock()
        defer { lock.unlock() }
        return streamRequests
    }

    var completeRequests: [ChatRequest] {
        lock.lock()
        defer { lock.unlock() }
        return completeRequestsStorage
    }

    var cancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelledStorage
    }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<CompletionEvent, Error> {
        lock.lock()
        let index = streamCalls
        streamCalls += 1
        streamRequests.append(request)
        lock.unlock()
        let events = index == 0 ? script : []
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }

    func complete(_ request: ChatRequest) async throws -> CompletionResult {
        let snapshot = recordComplete(request)
        if let error = snapshot.error { throw error }
        if let handler = snapshot.handler { return handler(request) }
        return snapshot.fallback
    }

    private func recordComplete(_ request: ChatRequest)
        -> (handler: ((ChatRequest) -> CompletionResult)?, error: Error?, fallback: CompletionResult)
    {
        lock.lock()
        defer { lock.unlock() }
        completeRequestsStorage.append(request)
        return (completeHandler, completeError, completeResult)
    }

    func cancel() {
        lock.lock()
        cancelledStorage = true
        lock.unlock()
    }
}

private final class CoordinateFakeRunner: ActionRunner {
    var actions: [Action] = []
    func run(_ action: Action, frame: Frame, table: ElementTable) async -> ActionResult {
        actions.append(action)
        return ActionResult.ok("hid-events", ms: 1)
    }
    func releaseHeld() {}
}

private func coordinateActionEvents(_ lines: [String]) -> [CompletionEvent] {
    [.model("qwen4"), .content(lines.joined(separator: "\n")), .finish("stop"), .done]
}

private func makeCoordinateLoop(_ lines: [String], frameJPEG: Data,
                                elements: [Element] = [],
                                completeResult: CompletionResult = CompletionResult(text: "keep"),
                                completeHandler: ((ChatRequest) -> CompletionResult)? = nil,
                                completeError: Error? = nil,
                                configure: (inout Config) -> Void)
    -> (Loop, SessionState, CoordinateFakeTransport, CoordinateFakeRunner)
{
    var config = Config()
    configure(&config)
    let display = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 640, heightPt: 400, scale: 1)
    let frame = Frame(seq: 1, ts: 0, width: 640, height: 400, display: display,
                      changedRect: [0, 0, 640, 400], heartbeat: false,
                      jpeg: frameJPEG, hash: "abc")
    let source = CoordinateFakeSource(frame: frame)
    let table = ElementTable(frameID: "f_1", builtAt: 0, elements: elements)
    let elementsSource = CoordinateFakeElements(table)
    let transport = CoordinateFakeTransport(coordinateActionEvents(lines))
    transport.completeResult = completeResult
    transport.completeHandler = completeHandler
    transport.completeError = completeError
    let runner = CoordinateFakeRunner()
    let deps = Loop.Deps(config: config, clock: SessionClock(), source: source,
                         elements: elementsSource, transport: transport, runner: runner,
                         confirmer: AlwaysAllowConfirmer(), recorder: NullRecorder(),
                         caps: Set(Verb.allCases), knownApps: [])
    let session = SessionState(id: "s_coord", task: "把周报第三段数字改成 42")
    return (Loop(deps: deps), session, transport, runner)
}

private func coordinateRequestRole(_ request: ChatRequest) -> String {
    if case .parts(let parts)? = request.messages.last?.content {
        let text = parts.compactMap(\.text).joined(separator: " ")
        if text.contains("drag start") { return "drag start" }
        if text.contains("drag end") { return "drag end" }
    }
    return ""
}

private func coordinateRefinementLoopChecks() async {
    guard let jpeg = coordinateTestJPEG(width: 640, height: 400) else {
        check.expect(false, "coordinate loop fixture jpeg failed")
        return
    }

    do {
        var config = Config()
        config.loop.maxSteps = 1
        let display = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 640, heightPt: 400, scale: 1)
        let frame = Frame(seq: 1, ts: 0, width: 640, height: 400, display: display,
                          changedRect: [0, 0, 640, 400], heartbeat: false, jpeg: jpeg, hash: "abc")
        let transport = CoordinateFakeTransport(coordinateActionEvents(["click 200 300"]))
        let runner = CoordinateFakeRunner()
        let deps = Loop.Deps(config: config, clock: SessionClock(),
                             source: CoordinateFakeSource(frame: frame),
                             elements: CoordinateFakeElements(ElementTable(frameID: "f_1", builtAt: 0, elements: [])),
                             transport: transport, runner: runner,
                             confirmer: AlwaysAllowConfirmer(), recorder: NullRecorder(),
                             caps: Set(Verb.allCases), knownApps: [])
        let loop = Loop(deps: deps)
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: SessionState(id: "s_off", task: "t"))
        check.expectEqual(transport.completeRequests.count, 0, "coordinate refinement off skips complete")
        check.expectEqual(runner.actions.first?.line, "click 200 300 left 1",
                          "coordinate refinement off keeps coordinate")
        check.expect(!events.contains { $0.hasPrefix("coordinate_refinement:") },
                     "coordinate refinement off emits no event")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click 200 300"], frameJPEG: jpeg,
            completeResult: CompletionResult(text: "180 280")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 1, "coordinate refinement calls complete once")
        check.expectEqual(runner.actions.first?.line, "click 180 280 left 1",
                          "coordinate refinement replaces target")
        check.expectEqual(session.history.last?.a, "click 180 280 left 1",
                          "coordinate refinement history uses refined line")
        check.expect(events.contains("coordinate_refinement: 200,300 -> 180,280"),
                     "coordinate refinement emits before/after event")
        if let request = transport.completeRequests.first {
            check.expectEqual(request.temperature, 0, "coordinate refinement request temperature")
            check.expectEqual(request.maxTokens, 32, "coordinate refinement request max_tokens")
            check.expectNil(request.stream, "coordinate refinement request non-streaming")
            check.expectEqual(request.chatTemplateKwargs?.enableThinking, false,
                              "coordinate refinement request thinking disabled")
            check.expectEqual(request.guidedGrammar, CoordinateRefiner.refineEBNF,
                              "coordinate refinement request grammar")
            if case .parts(let parts)? = request.messages.last?.content {
                check.expectEqual(parts.count, 2, "coordinate refinement request image part")
                check.expect(parts.first?.text?.contains("任务是") != true,
                             "coordinate refinement uses its own prompt")
            } else {
                check.expect(false, "coordinate refinement request user content not parts")
            }
        } else {
            check.expect(false, "coordinate refinement request missing")
        }
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click 200 300"], frameJPEG: jpeg,
            completeResult: CompletionResult(text: "keep")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 1, "coordinate refinement keep calls complete")
        check.expectEqual(runner.actions.first?.line, "click 200 300 left 1",
                          "coordinate refinement keep retains coordinate")
        check.expect(events.contains("coordinate_refinement: keep 200,300"),
                     "coordinate refinement keep event")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click 200 300"], frameJPEG: jpeg,
            completeResult: CompletionResult(text: "9999 -5")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 1, "coordinate refinement clamp calls complete")
        check.expectEqual(runner.actions.first?.line, "click 639 0 left 1",
                          "coordinate refinement clamps refined point to frame")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click 200 300"], frameJPEG: jpeg,
            completeResult: CompletionResult(text: "not a coordinate")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 1, "coordinate refinement parse failure calls complete")
        check.expectEqual(runner.actions.first?.line, "click 200 300 left 1",
                          "coordinate refinement parse failure falls back")
        check.expect(events.contains("coordinate_refinement: skip unparsable"),
                     "coordinate refinement parse failure event")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click 200 300"], frameJPEG: jpeg,
            completeError: InferenceError(status: 503, code: "model_not_ready", message: "no")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 1, "coordinate refinement request error calls complete")
        check.expectEqual(runner.actions.first?.line, "click 200 300 left 1",
                          "coordinate refinement request error falls back")
        check.expect(events.contains("coordinate_refinement: skip request_failed"),
                     "coordinate refinement request error event")
    }

    do {
        let element = Element(n: 1, pid: 1, role: "button", label: "OK", value: "",
                              box: [10, 10, 20, 20], center: [20, 20], enabled: true,
                              secure: false, window: "")
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["click #1"], frameJPEG: jpeg, elements: [element]) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 0, "coordinate refinement skips element target")
        check.expectEqual(runner.actions.first?.line, "click #1 left 1",
                          "coordinate refinement leaves element target unchanged")
    }

    do {
        var config = Config()
        config.loop.maxSteps = 1
        let display = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 640, heightPt: 400, scale: 1)
        let frame = Frame(seq: 1, ts: 0, width: 640, height: 400, display: display,
                          changedRect: [0, 0, 640, 400], heartbeat: false, jpeg: jpeg, hash: "abc")
        let transport = CoordinateFakeTransport(coordinateActionEvents(["drag 100 100 300 300"]))
        let runner = CoordinateFakeRunner()
        let deps = Loop.Deps(config: config, clock: SessionClock(),
                             source: CoordinateFakeSource(frame: frame),
                             elements: CoordinateFakeElements(ElementTable(frameID: "f_1", builtAt: 0, elements: [])),
                             transport: transport, runner: runner,
                             confirmer: AlwaysAllowConfirmer(), recorder: NullRecorder(),
                             caps: Set(Verb.allCases), knownApps: [])
        let loop = Loop(deps: deps)
        _ = await loop.run(task: "把周报第三段数字改成 42", session: SessionState(id: "s_off_drag", task: "t"))
        check.expectEqual(transport.completeRequests.count, 0, "coordinate refinement off skips drag complete")
        check.expectEqual(runner.actions.first?.line, "drag 100 100 300 300",
                          "coordinate refinement off keeps drag")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["drag 100 100 300 300"], frameJPEG: jpeg,
            completeHandler: { request in
                let role = coordinateRequestRole(request)
                if role == "drag start" { return CompletionResult(text: "110 120") }
                if role == "drag end" { return CompletionResult(text: "290 280") }
                return CompletionResult(text: "keep")
            }) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 2,
                          "drag refinement calls complete for both endpoints")
        check.expectEqual(runner.actions.first?.line, "drag 110 120 290 280",
                          "drag refinement replaces start and end")
        check.expectEqual(session.history.last?.a, "drag 110 120 290 280",
                          "drag refinement history uses refined drag")
        check.expect(events.contains("coordinate_refinement: drag start 100,100 -> 110,120"),
                     "drag start refinement event")
        check.expect(events.contains("coordinate_refinement: drag end 300,300 -> 290,280"),
                     "drag end refinement event")
        if let request = transport.completeRequests.first {
            check.expectEqual(request.temperature, 0, "drag refinement request temperature")
            check.expectEqual(request.maxTokens, 32, "drag refinement request max_tokens")
            check.expectNil(request.stream, "drag refinement request non-streaming")
            check.expectEqual(request.chatTemplateKwargs?.enableThinking, false,
                              "drag refinement request thinking disabled")
            check.expectEqual(request.guidedGrammar, CoordinateRefiner.refineEBNF,
                              "drag refinement request grammar")
        } else {
            check.expect(false, "drag refinement request missing")
        }
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["drag 100 100 200 200 300 300"], frameJPEG: jpeg,
            completeHandler: { request in
                let role = coordinateRequestRole(request)
                if role == "drag start" { return CompletionResult(text: "110 120") }
                if role == "drag end" { return CompletionResult(text: "290 280") }
                return CompletionResult(text: "keep")
            }) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 2,
                          "multi-point drag refinement calls complete twice")
        check.expectEqual(runner.actions.first?.line, "drag 110 120 200 200 290 280",
                          "multi-point drag refinement replaces endpoints only")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["drag 100 100 300 300"], frameJPEG: jpeg,
            completeHandler: { request in
                let role = coordinateRequestRole(request)
                if role == "drag start" { return CompletionResult(text: "keep") }
                if role == "drag end" { return CompletionResult(text: "garbage") }
                return CompletionResult(text: "keep")
            }) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 2,
                          "drag refinement keep/unparsable calls complete twice")
        check.expectEqual(runner.actions.first?.line, "drag 100 100 300 300",
                          "drag refinement keep/unparsable keeps drag")
        check.expect(events.contains("coordinate_refinement: drag start keep 100,100"),
                     "drag start keep event")
        check.expect(events.contains("coordinate_refinement: drag end skip unparsable"),
                     "drag end unparsable skip event")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["drag 100 100 300 300"], frameJPEG: jpeg,
            completeError: InferenceError(status: 503, code: "model_not_ready", message: "no")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        var events: [String] = []
        loop.onEvent = { events.append($0) }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 2,
                          "drag refinement error calls complete twice")
        check.expectEqual(runner.actions.first?.line, "drag 100 100 300 300",
                          "drag refinement error falls back")
        check.expect(events.contains("coordinate_refinement: drag start skip request_failed"),
                     "drag start request failure event")
        check.expect(events.contains("coordinate_refinement: drag end skip request_failed"),
                     "drag end request failure event")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["drag 100 100 300 300"], frameJPEG: jpeg,
            completeHandler: { request in
                let role = coordinateRequestRole(request)
                if role == "drag start" { return CompletionResult(text: "9999 -5") }
                if role == "drag end" { return CompletionResult(text: "keep") }
                return CompletionResult(text: "keep")
            }) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 2,
                          "drag refinement clamp calls complete twice")
        check.expectEqual(runner.actions.first?.line, "drag 639 0 300 300",
                          "drag refinement clamps start and keeps end")
    }

    do {
        let (loop, session, transport, runner) = makeCoordinateLoop(
            ["scroll 200 300 300"], frameJPEG: jpeg,
            completeResult: CompletionResult(text: "120 120")) {
            $0.loop.maxSteps = 1
            $0.loop.coordinateRefinement = true
        }
        _ = await loop.run(task: "把周报第三段数字改成 42", session: session)
        check.expectEqual(transport.completeRequests.count, 0, "coordinate refinement skips scroll")
        check.expectEqual(runner.actions.first?.line, "scroll 200 300 300",
                          "coordinate refinement leaves scroll unchanged")
    }
}

private extension Checks {
    func expectNoThrowCoord<T>(_ body: @autoclosure () throws -> T,
                               _ what: @autoclosure () -> String,
                               file: String = #fileID, line: Int = #line)
    {
        do {
            _ = try body()
            expect(true, "", file: file, line: line)
        } catch {
            expect(false, "\(what()): unexpected error \(error)", file: file, line: line)
        }
    }
}
