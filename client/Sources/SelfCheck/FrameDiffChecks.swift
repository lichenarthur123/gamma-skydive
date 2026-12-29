import CoreGraphics
import Foundation
import ImageIO
import GammaSkydiveCore

/// Synthetic grayscale JPEG with a flat background and filled rectangles,
/// row 0 = top of the frame.
private func frameDiffTestJPEG(width: Int, height: Int, base: UInt8 = 120,
                               rects: [(x: Int, y: Int, w: Int, h: Int, value: UInt8)]) -> Data?
{
    var pixels = [UInt8](repeating: base, count: width * height)
    for rect in rects {
        for y in max(0, rect.y)..<min(height, rect.y + rect.h) {
            for x in max(0, rect.x)..<min(width, rect.x + rect.w) {
                pixels[y * width + x] = rect.value
            }
        }
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent)
    else { return nil }
    let output = CFDataCreateMutable(nil, 0)!
    guard let destination = CGImageDestinationCreateWithData(
        output, "public.jpeg" as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image,
                               [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
}

private let frameDiffBannedWords = ["企鹅", "落水", "雪地", "画布", "墨水", "桥", "缺口",
                                    "鱼", "小鱼", "杯子", "杯"]

private func expectCleanFrameDiffText(_ text: String, _ label: String) {
    for word in frameDiffBannedWords {
        check.expect(!text.contains(word), "\(label): text must not contain case word \(word)")
    }
}

private func regionBox(_ region: FrameDiff.Region) -> [Int] {
    [region.x, region.y, region.width, region.height]
}

private func boxClose(_ region: FrameDiff.Region, x: Int, y: Int, w: Int, h: Int,
                      tolerance: Int) -> Bool
{
    abs(region.x - x) <= tolerance && abs(region.y - y) <= tolerance
        && abs(region.width - w) <= tolerance && abs(region.height - h) <= tolerance
}

private final class FrameDiffFakeSource: FrameSource {
    var frames: [Frame]
    private var index = 0

    init(_ frames: [Frame]) { self.frames = frames }

    func latest(after ts: Double, waitMs: Int) -> Frame? {
        defer { if index + 1 < frames.count { index += 1 } }
        return frames[min(index, frames.count - 1)]
    }
    func changed(since ts: Double) -> Bool { true }
    func markAction(at ts: Double) {}
    func quietFor(ms: Int) -> Bool { true }
    func stop() {}
}

private final class FrameDiffFakeElements: ElementSource {
    var table: ElementTable
    init(_ table: ElementTable) { self.table = table }
    func build(frame: Frame) -> ElementTable { table }
}

private final class FrameDiffFakeTransport: ModelTransport {
    var scripts: [[CompletionEvent]]
    var requests: [ChatRequest] = []
    init(_ scripts: [[CompletionEvent]]) { self.scripts = scripts }
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<CompletionEvent, Error> {
        let events = scripts[min(requests.count, scripts.count - 1)]
        requests.append(request)
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }
    func complete(_ request: ChatRequest) async throws -> CompletionResult {
        CompletionResult(text: "ok \"done\"")
    }
    func cancel() {}
}

private final class FrameDiffFakeRunner: ActionRunner {
    var actions: [Action] = []
    func run(_ action: Action, frame: Frame, table: ElementTable) async -> ActionResult {
        actions.append(action)
        return ActionResult.ok("fd", ms: 1)
    }
    func releaseHeld() {}
}

private func frameDiffEvents(_ lines: [String]) -> [CompletionEvent] {
    [.model("test"), .content(lines.joined(separator: "\n")), .finish("stop"), .done]
}

private func frameDiffUserText(_ request: ChatRequest?) -> String {
    guard let last = request?.messages.last else { return "" }
    switch last.content {
    case .text(let text):
        return text
    case .parts(let parts):
        return parts.compactMap(\.text).joined(separator: "\n")
    }
}

private func frameDiffFrame(seq: UInt32, ts: Double, jpeg: Data) -> Frame {
    Frame(seq: seq, ts: ts, width: 640, height: 400,
          display: DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 640, heightPt: 400, scale: 1),
          changedRect: [0, 0, 640, 400], heartbeat: false, jpeg: jpeg, hash: "h\(seq)")
}

func frameDiffChecks() async {
    let width = 640, height = 400
    guard let blank = frameDiffTestJPEG(width: width, height: height, base: 120, rects: []),
          let oneBlock = frameDiffTestJPEG(width: width, height: height, base: 120,
                                           rects: [(x: 128, y: 96, w: 64, h: 64, value: 30)]),
          let movedBlock = frameDiffTestJPEG(width: width, height: height, base: 120,
                                             rects: [(x: 352, y: 224, w: 64, h: 64, value: 30)]),
          let recoloredBlock = frameDiffTestJPEG(width: width, height: height, base: 120,
                                                 rects: [(x: 128, y: 96, w: 64, h: 64, value: 230)]),
          let manyBlocks = frameDiffTestJPEG(width: width, height: height, base: 120, rects: [
              (x: 32, y: 32, w: 32, h: 32, value: 20),
              (x: 224, y: 32, w: 64, h: 64, value: 20),
              (x: 416, y: 160, w: 96, h: 96, value: 20),
              (x: 32, y: 224, w: 64, h: 128, value: 20),
          ])
    else {
        check.expect(false, "frame diff synthetic jpeg encoding failed")
        return
    }

    do {
        guard let obs = FrameDiff.compare(oldJPEG: blank, newJPEG: blank,
                                          frameWidth: width, frameHeight: height)
        else {
            check.expect(false, "frame diff same image returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 0, "frame diff same image has no regions")
        check.expectEqual(obs.text, "与上一帧相比，画面基本无变化", "frame diff same image text")
        expectCleanFrameDiffText(obs.text, "same image")
    }

    do {
        guard let obs = FrameDiff.compare(oldJPEG: blank, newJPEG: oneBlock,
                                          frameWidth: width, frameHeight: height)
        else {
            check.expect(false, "frame diff block returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 1, "frame diff one block region count")
        if let region = obs.regions.first {
            check.expect(boxClose(region, x: 128, y: 96, w: 64, h: 64, tolerance: 16),
                         "frame diff one block bbox \(regionBox(region))")
            check.expect(region.x >= 0 && region.x < width && region.width > 0
                            && region.x + region.width <= width,
                         "frame diff one block inside frame width")
            check.expect(region.y >= 0 && region.y < height && region.height > 0
                            && region.y + region.height <= height,
                         "frame diff one block inside frame height")
        }
        check.expect(obs.text.hasPrefix("与上一帧相比，画面变化区域：1) x="),
                     "frame diff one block text prefix")
        check.expect(obs.text.contains(" y=") && obs.text.contains(" w=") && obs.text.contains(" h="),
                     "frame diff one block text fields")
        check.expect(!obs.text.contains("2)"), "frame diff one block has single item")
        expectCleanFrameDiffText(obs.text, "one block")
    }

    do {
        guard let obs = FrameDiff.compare(oldJPEG: oneBlock, newJPEG: recoloredBlock,
                                          frameWidth: width, frameHeight: height)
        else {
            check.expect(false, "frame diff recolor returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 1, "frame diff recolor single region")
        if let region = obs.regions.first {
            check.expect(boxClose(region, x: 128, y: 96, w: 64, h: 64, tolerance: 16),
                         "frame diff recolor bbox \(regionBox(region))")
            check.expect(region.meanDiff > 50, "frame diff recolor diff is strong")
        }
    }

    do {
        guard let obs = FrameDiff.compare(oldJPEG: oneBlock, newJPEG: movedBlock,
                                          frameWidth: width, frameHeight: height)
        else {
            check.expect(false, "frame diff move returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 2, "frame diff move has two regions")
        let oldMatch = obs.regions.first { boxClose($0, x: 128, y: 96, w: 64, h: 64, tolerance: 16) }
        let newMatch = obs.regions.first { boxClose($0, x: 352, y: 224, w: 64, h: 64, tolerance: 16) }
        check.expect(oldMatch != nil, "frame diff move includes vacated bbox")
        check.expect(newMatch != nil, "frame diff move includes occupied bbox")
        check.expect(obs.text.contains("1)") && obs.text.contains("2)") && !obs.text.contains("3)"),
                     "frame diff move text lists both regions")
        expectCleanFrameDiffText(obs.text, "moved block")
    }

    do {
        guard let obs = FrameDiff.compare(oldJPEG: blank, newJPEG: manyBlocks,
                                          frameWidth: width, frameHeight: height)
        else {
            check.expect(false, "frame diff many blocks returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 3, "frame diff caps regions at three")
        check.expect(obs.regions[0].cellCount >= obs.regions[1].cellCount
                        && obs.regions[1].cellCount >= obs.regions[2].cellCount,
                     "frame diff regions sorted by area")
        check.expect(boxClose(obs.regions[0], x: 416, y: 160, w: 96, h: 96, tolerance: 16),
                     "frame diff largest region first \(regionBox(obs.regions[0]))")
        check.expect(boxClose(obs.regions[1], x: 32, y: 224, w: 64, h: 128, tolerance: 16),
                     "frame diff second largest region second \(regionBox(obs.regions[1]))")
        check.expect(boxClose(obs.regions[2], x: 224, y: 32, w: 64, h: 64, tolerance: 16),
                     "frame diff third largest region third \(regionBox(obs.regions[2]))")
        check.expect(obs.text.contains("3)") && !obs.text.contains("4)"),
                     "frame diff text honors region cap")
        expectCleanFrameDiffText(obs.text, "many blocks")

        if let two = FrameDiff.compare(oldJPEG: blank, newJPEG: manyBlocks,
                                       frameWidth: width, frameHeight: height, maxRegions: 2)
        {
            check.expectEqual(two.regions.count, 2, "frame diff honors custom max regions")
        } else {
            check.expect(false, "frame diff custom max regions returned nil")
        }
    }

    do {
        check.expectNil(FrameDiff.compare(oldJPEG: nil, newJPEG: blank,
                                          frameWidth: width, frameHeight: height),
                        "frame diff nil previous frame")
        check.expectNil(FrameDiff.compare(oldJPEG: Data([0xFF, 0xD8, 0x00]), newJPEG: blank,
                                          frameWidth: width, frameHeight: height),
                        "frame diff bad previous jpeg")
        check.expectNil(FrameDiff.compare(oldJPEG: blank, newJPEG: Data([0x01, 0x02]),
                                          frameWidth: width, frameHeight: height),
                        "frame diff bad current jpeg")
        check.expectNil(FrameDiff.compare(oldJPEG: blank, newJPEG: oneBlock,
                                          frameWidth: 0, frameHeight: height),
                        "frame diff invalid frame width")
    }

    do {
        // Grid cells are 8/160 of the longest side; threshold controls sensitivity.
        guard let obs = FrameDiff.compare(oldJPEG: blank, newJPEG: oneBlock,
                                          frameWidth: width, frameHeight: height,
                                          threshold: 250)
        else {
            check.expect(false, "frame diff high threshold returned nil")
            return
        }
        check.expectEqual(obs.regions.count, 0, "frame diff high threshold drops weak diffs")
    }

    do {
        let start = Date()
        _ = FrameDiff.compare(oldJPEG: oneBlock, newJPEG: movedBlock,
                              frameWidth: width, frameHeight: height)
        let elapsedMS = Date().timeIntervalSince(start) * 1000
        check.expect(elapsedMS < 500, "frame diff runs fast (got \(Int(elapsedMS)) ms)")
    }

    do {
        let c = Config()
        check.expectEqual(c.loop.frameDiffObservation, false, "frame_diff_observation default off")
        do {
            try c.validate()
            check.expect(true, "frame diff config defaults validate")
        } catch {
            check.expect(false, "frame diff config defaults validate: \(error)")
        }
        if let parsed = try? Config.decode(Data(#"{"loop":{"frame_diff_observation":true}}"#.utf8)) {
            check.expectEqual(parsed.loop.frameDiffObservation, true, "frame_diff_observation override")
            check.expectEqual(parsed.loop.maxSteps, 40, "frame_diff_observation keeps loop defaults")
            check.expectEqual(parsed.loop.driftCompensation, false, "frame_diff_observation keeps drift default")
        } else {
            check.expect(false, "frame_diff_observation config rejected")
        }
        if let parsed = try? Config.decode(Data(#"{"loop":{}}"#.utf8)) {
            check.expectEqual(parsed.loop.frameDiffObservation, false,
                              "frame_diff_observation empty loop keeps default")
        } else {
            check.expect(false, "empty loop config rejected")
        }
        if let error = check.expectThrows("invalid frame_diff_observation type", {
            try Config.decode(Data(#"{"loop":{"frame_diff_observation":"yes"}}"#.utf8))
        }) {
            check.expect(error is ConfigError, "invalid frame_diff_observation type error")
        }
    }

    await frameDiffLoopChecks(blank: blank, oneBlock: oneBlock, movedBlock: movedBlock)
}

private func frameDiffLoopChecks(blank: Data, oneBlock: Data, movedBlock: Data) async {
    let element1 = Element(n: 1, pid: 1, role: "button", label: "A", value: "", box: [10, 10, 20, 20],
                           center: [20, 20], enabled: true, secure: false, window: "")
    let element2 = Element(n: 2, pid: 1, role: "button", label: "B", value: "", box: [40, 10, 20, 20],
                           center: [50, 20], enabled: true, secure: false, window: "")
    let table = ElementTable(frameID: "f_1", builtAt: 0, elements: [element1, element2])
    let frameA = frameDiffFrame(seq: 1, ts: 0, jpeg: blank)
    let frameB = frameDiffFrame(seq: 2, ts: 1, jpeg: oneBlock)
    let frameC = frameDiffFrame(seq: 3, ts: 2, jpeg: movedBlock)
    let scripts = [
        frameDiffEvents(["click #1"]),
        frameDiffEvents(["click #2"]),
        frameDiffEvents(["click #1"]),
    ]

    final class EventLog {
        var lines: [String] = []
    }

    func makeHarness(enabled: Bool, frames: [Frame], observation: (() -> String?)? = nil)
        -> (Loop, SessionState, FrameDiffFakeTransport, EventLog)
    {
        var config = Config()
        config.loop.maxSteps = frames.count
        config.loop.frameDiffObservation = enabled
        let transport = FrameDiffFakeTransport(scripts)
        let deps = Loop.Deps(config: config, clock: SessionClock(),
                             source: FrameDiffFakeSource(frames),
                             elements: FrameDiffFakeElements(table),
                             transport: transport, runner: FrameDiffFakeRunner(),
                             confirmer: AlwaysAllowConfirmer(), recorder: NullRecorder(),
                             caps: Set(Verb.allCases), knownApps: [],
                             stepObservation: observation)
        let loop = Loop(deps: deps)
        let events = EventLog()
        loop.onEvent = { events.lines.append($0) }
        return (loop, SessionState(id: "s_fd", task: "test"), transport, events)
    }

    do {
        let (loop, session, transport, events) = makeHarness(enabled: false, frames: [frameA, frameB])
        _ = await loop.run(task: "test", session: session)
        check.expect(!events.lines.contains { $0.hasPrefix("frame_diff:") },
                     "frame diff off emits no frame_diff event")
        check.expect(!frameDiffUserText(transport.requests.last).contains("与上一帧相比"),
                     "frame diff off injects no observation")
    }

    do {
        let (loop, session, transport, events) = makeHarness(enabled: true, frames: [frameA, frameB, frameC])
        _ = await loop.run(task: "test", session: session)
        check.expectEqual(transport.requests.count, 3, "frame diff loop sent three prompts")
        let first = frameDiffUserText(transport.requests.first)
        let second = frameDiffUserText(transport.requests[1])
        let third = frameDiffUserText(transport.requests[2])
        check.expect(!first.contains("与上一帧相比"), "frame diff first step injects nothing")
        check.expect(events.lines.contains("frame_diff: skip no_previous_frame"),
                     "frame diff first step logs skip")
        check.expect(events.lines.contains("frame_diff: 1"), "frame diff second step logs region count")
        check.expect(events.lines.contains("frame_diff: 2"), "frame diff third step logs region count")
        check.expect(second.contains("观察：与上一帧相比，画面变化区域：1) x="),
                     "frame diff second step injected into prompt notes")
        check.expect(third.contains("观察：与上一帧相比，画面变化区域：1)")
                        && third.contains("2)"),
                     "frame diff third step injected into prompt notes")
        check.expect(session.notes.contains("与上一帧相比"), "frame diff observation stored in notes")
    }

    do {
        var calls = 0
        let (loop, session, transport, _) = makeHarness(
            enabled: true, frames: [frameA, frameB], observation: {
                calls += 1
                return "游戏事件：测试事件"
            })
        _ = await loop.run(task: "test", session: session)
        check.expectEqual(calls, 2, "frame diff loop keeps observation hook per step")
        let second = frameDiffUserText(transport.requests[1])
        check.expect(second.contains("观察：游戏事件：测试事件"),
                     "frame diff merges event observation")
        check.expect(second.contains("与上一帧相比，画面变化区域：1)"),
                     "frame diff merges frame observation")
        check.expect(session.notes.contains("游戏事件：测试事件")
                        && session.notes.contains("与上一帧相比"),
                     "frame diff merge keeps both in session notes")
    }

    do {
        let (loop, session, transport, events) = makeHarness(
            enabled: true, frames: [frameA, frameA])
        _ = await loop.run(task: "test", session: session)
        let second = frameDiffUserText(transport.requests[1])
        check.expect(second.contains("与上一帧相比，画面基本无变化"),
                     "frame diff unchanged steps reports no change")
        check.expect(events.lines.contains("frame_diff: 0"), "frame diff unchanged logs zero regions")
    }
}
