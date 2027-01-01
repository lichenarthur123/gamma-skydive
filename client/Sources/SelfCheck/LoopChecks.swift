import Foundation
import GammaSkydiveCore

private final class FakeSource: FrameSource {
    var frame: Frame
    var changingHash = false
    var changedSince = true
    var stopped = false
    var marked: [Double] = []
    /// Frames handed out by non-blocking `latest(after:waitMs: 0)` lookups.
    var queued: [Frame] = []
    private var calls = 0

    init(frame: Frame) { self.frame = frame }

    func latest(after ts: Double, waitMs: Int) -> Frame? {
        calls += 1
        if waitMs == 0, !queued.isEmpty { return queued.removeFirst() }
        var f = frame
        if changingHash { f.hash = "h\(calls)" }
        return f
    }
    func changed(since ts: Double) -> Bool { changedSince }
    func markAction(at ts: Double) { marked.append(ts) }
    func quietFor(ms: Int) -> Bool { true }
    func stop() { stopped = true }
}

private final class FakeElements: ElementSource {
    var table: ElementTable
    var tables: [ElementTable] = []
    var builds = 0

    init(_ table: ElementTable) { self.table = table }

    func build(frame: Frame) -> ElementTable {
        builds += 1
        if !tables.isEmpty { return tables[min(builds - 1, tables.count - 1)] }
        return table
    }
}

private final class FakeTransport: ModelTransport {
    var scripts: [[CompletionEvent]]
    var requests: [ChatRequest] = []
    var verifyResult = CompletionResult(text: "ok \"done\"")
    var verifyError: Error?
    var verifyCalls = 0
    var verifyRequests: [ChatRequest] = []
    var streamError: Error?
    var cancelled = false
    var onStream: ((Int, ChatRequest) -> Void)?

    init(_ script: [CompletionEvent]) { self.scripts = [script] }

    func stream(_ request: ChatRequest) -> AsyncThrowingStream<CompletionEvent, Error> {
        let index = requests.count
        requests.append(request)
        onStream?(index, request)
        if let streamError {
            return AsyncThrowingStream { $0.finish(throwing: streamError) }
        }
        let events = scripts.isEmpty ? [] : scripts[min(index, scripts.count - 1)]
        return AsyncThrowingStream { continuation in
            for event in events { continuation.yield(event) }
            continuation.finish()
        }
    }

    func complete(_ request: ChatRequest) async throws -> CompletionResult {
        verifyCalls += 1
        verifyRequests.append(request)
        if let verifyError { throw verifyError }
        return verifyResult
    }

    func cancel() { cancelled = true }
}

private final class FakeRunner: ActionRunner {
    var actions: [Action] = []
    var result = ActionResult.ok("hid-events", ms: 1)
    var releases = 0
    var onRun: ((Action) -> Void)?

    func run(_ action: Action, frame: Frame, table: ElementTable) async -> ActionResult {
        actions.append(action)
        onRun?(action)
        return result
    }

    func releaseHeld() { releases += 1 }
}

private final class CapturingRecorder: Recorder {
    var records: [StepRecord] = []
    var frames = 0
    var elementTables: [[String]] = []

    func append(_ record: StepRecord) { records.append(record) }
    func save(frame: Frame, elements: [String]) {
        frames += 1
        elementTables.append(elements)
    }
}

private struct DenyAll: Confirmer {
    func confirm(_ prompt: String) async -> Bool { false }
}

private let testDisplay = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 1280, heightPt: 800, scale: 1)

private func testFrame() -> Frame {
    Frame(seq: 1, ts: 0, width: 1280, height: 800, display: testDisplay,
          changedRect: [0, 0, 1280, 800], heartbeat: false,
          jpeg: Data([0xFF, 0xD8, 0x00]), hash: "abc")
}

private func testElement(_ n: Int) -> Element {
    Element(n: n, pid: 1, role: "button", label: "OK", value: "", box: [10, 10, 20, 20],
            center: [20, 20], enabled: true, secure: false, window: "")
}

private func testTable(_ elements: [Element] = []) -> ElementTable {
    ElementTable(frameID: "f_1", builtAt: 0, elements: elements)
}

private func actionEvents(_ lines: [String], model: String = "qwen4",
                          finish: String = "stop",
                          usage: ChatUsage? = ChatUsage(promptTokens: 100, completionTokens: 20,
                                                        totalTokens: 120)) -> [CompletionEvent]
{
    var events: [CompletionEvent] = []
    if !model.isEmpty { events.append(.model(model)) }
    if !lines.isEmpty { events.append(.content(lines.joined(separator: "\n"))) }
    events.append(.finish(finish))
    if let usage { events.append(.usage(usage)) }
    events.append(.done)
    return events
}

private struct Harness {
    let loop: Loop
    let session: SessionState
    let source: FakeSource
    let elements: FakeElements
    let transport: FakeTransport
    let runner: FakeRunner
}

private func makeLoop(_ script: [CompletionEvent], elements: [Element] = [],
                      confirmer: Confirmer = AlwaysAllowConfirmer(),
                      recorder: Recorder = NullRecorder(),
                      configure: (inout Config) -> Void = { _ in },
                      stepObservation: (() -> String?)? = nil) -> Harness
{
    var config = Config()
    configure(&config)
    let clock = SessionClock()
    let source = FakeSource(frame: testFrame())
    let elementsSource = FakeElements(testTable(elements))
    let transport = FakeTransport(script)
    let runner = FakeRunner()
    let deps = Loop.Deps(config: config, clock: clock, source: source, elements: elementsSource,
                         transport: transport, runner: runner, confirmer: confirmer,
                         recorder: recorder, caps: Set(Verb.allCases), knownApps: [],
                         stepObservation: stepObservation)
    return Harness(loop: Loop(deps: deps), session: SessionState(id: "s_test", task: "test"),
                   source: source, elements: elementsSource, transport: transport, runner: runner)
}

private func userText(_ request: ChatRequest?) -> String {
    guard let last = request?.messages.last else { return "" }
    switch last.content {
    case .text(let text):
        return text
    case .parts(let parts):
        return parts.compactMap(\.text).joined(separator: "\n")
    }
}

func doneGuardChecks() {
    let negatives: [(String, String)] = [
        ("结算画面显示：未过关 · 140/1000，结果：落水过多，落水5次，本次运行结束。", "未过关"),
        ("任务未完成，还需要继续", "未完成"),
        ("测试未通过", "未通过"),
        ("游戏失败", "失败"),
        ("最终得分为 0", "得分为 0"),
        ("请求超时", "超时"),
        ("未达标", "未达标"),
        ("目标未达成", "目标未达成"),
        ("得分 0 分", "0 分"),
        ("The test did not pass", "did not pass"),
        ("Task failed", "failed"),
        ("Timeout waiting for result", "timeout"),
        ("Operation incomplete", "incomplete"),
        ("not completed", "not completed"),
        ("game over without reaching the target", "game over without"),
        ("没有过关", "没有过关"),
        ("没成功", "没成功"),
        ("不满足要求", "不满足要求"),
        ("任务失败：无法继续", "任务失败"),
        ("游戏已结束，结算画面显示：得分 45/300，正确率 1/5，最高关 L1，选择中位用时 8.13 秒，指针跟踪 0%。5 轮已全部完成。",
         "游戏已结束"),
        ("本局结束", "本局结束"),
        ("本局已经结束", "本局已经结束"),
        ("结算画面显示结果", "结算"),
        ("正确率 1/5", "正确率 1/5"),
        ("准确率 2/3", "准确率 2/3"),
        ("accuracy 1/5", "accuracy 1/5"),
    ]
    for (text, expected) in negatives {
        check.expectEqual(DoneGuard.negativeConclusion(in: text), expected,
                          "done guard negative: \(text)")
    }

    let positives = [
        "全部完成",
        "已通过验证",
        "没有失败记录",
        "已导出成功",
        "没有超时",
        "任务已完成，文件已导出",
        "操作成功完成",
        "已保存并导出 xlsx 文件",
        "All tasks completed successfully",
        "Verification passed",
        "No failures recorded",
        "No timeout occurred",
        "已通过测试，没有失败",
        "本次操作未出现超时",
        "通关成功",
        "游戏结束：恭喜通关成功",
        "completed with zero failures",
        "已结束",
        "任务已结束",
        "完成 1/2 项",
        "已完成 5/5 项",
        "任务结束，共完成 2/2 项",
        "正确率 5/5，全部完成",
        "得分 300/300",
        "得分 300/300，通关成功",
        "游戏已结束，恭喜通关成功",
        "本局结束，挑战成功",
        "结算画面显示通关成功",
        "Score: 300/300",
        "accuracy 5/5, victory",
        "得分 45/300",
        "得分：45/300",
        "得分 702/1000",
        "已到达终点，得分 702/1000",
        "已过关，得分 702/1000",
        "Score: 45/300",
        "scored 45/300",
    ]
    for text in positives {
        check.expectNil(DoneGuard.negativeConclusion(in: text),
                        "done guard positive: \(text)")
    }
    check.expectNil(DoneGuard.negativeConclusion(in: "结果：落水过多"),
                    "done guard ignores case-specific wording")
    check.expectNil(DoneGuard.negativeConclusion(in: nil), "done guard nil")
    check.expectNil(DoneGuard.negativeConclusion(in: ""), "done guard empty")
    check.expectNil(DoneGuard.negativeConclusion(in: "   "), "done guard blank")

    for text in ["正确率 5/5", "结算画面已显示", "游戏已结束，本轮全部完成",
                 "正确率 1/5"] {
        check.expect(DoneGuard.requiresSuccessEvidence(in: text),
                     "metric done requires evidence: \(text)")
    }
    for text in ["已导出成功，全部完成", "通关成功", "任务完成，得分 300/300",
                 "已打开游戏", "全部完成", "得分 300/300", "得分 702/1000",
                 "已到达终点，得分 702/1000", "Score: 300/300", "scored 45/300"] {
        check.expect(!DoneGuard.requiresSuccessEvidence(in: text),
                     "metric done evidence not required: \(text)")
    }
    check.expect(!DoneGuard.requiresSuccessEvidence(in: nil), "evidence nil")
    check.expect(!DoneGuard.requiresSuccessEvidence(in: ""), "evidence empty")
    check.expect(!DoneGuard.requiresSuccessEvidence(in: "   "), "evidence blank")
}

func loopChecks() async {
    doneGuardChecks()
    do {
        let recorder = CapturingRecorder()
        let h = makeLoop(actionEvents(["click #1", "done \"已保存\""]), elements: [testElement(1)],
                         recorder: recorder)
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "done outcome")
        check.expectEqual(result.steps, 1, "done steps")
        check.expectEqual(result.reason, "已保存", "done reason")
        check.expectEqual(h.transport.verifyCalls, 1, "verify called")
        check.expect(h.runner.actions.isEmpty == false, "done keeps the earlier click")
        check.expectEqual(h.session.status, SessionStatus.done, "done status")
        check.expectEqual(recorder.records.first?.model, "qwen4", "recorded model")
        check.expectEqual(recorder.records.first?.usage,
                          ChatUsage(promptTokens: 100, completionTokens: 20, totalTokens: 120),
                          "recorded usage")
        check.expect(recorder.records.first?.promptDigest.isEmpty == false, "recorded prompt digest")
        check.expect((recorder.records.first?.timing.ttftMS ?? -1) >= 0, "recorded timing")
    }

    do {
        let h = makeLoop(actionEvents(["done \"ok\""]))
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "done without actions outcome")
        check.expectEqual(h.transport.verifyCalls, 1, "done without actions still verifies")
        check.expect(h.transport.verifyRequests.first?.messages.first.map { req in
            if case .parts(let parts) = req.content {
                return parts.first?.text?.contains("(无)") == true
            }
            return false
        } == true, "done without actions sends empty action list")
        check.expect(h.runner.actions.isEmpty, "done injects nothing")
    }

    do {
        let recorder = CapturingRecorder()
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]),
                         elements: [testElement(1)], recorder: recorder)
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(recorder.records.count, 1, "done records the step")
        check.expectEqual(recorder.records.first?.actions,
                          ["click #1 left 1", "done \"x\""], "recorded step keeps the actions")
        check.expectEqual(recorder.elementTables.first, ["#1 button \"OK\" @20,20"],
                          "recorded element table")
        check.expectEqual(recorder.records.first?.raw, "click #1 left 1\ndone \"x\"",
                          "recorded raw lines")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]),
                         elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.transport.verifyResult = CompletionResult(text: "reject \"not saved\"")
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted, "rejected done stays non-terminal")
        check.expect(h.session.status != .done, "rejected done does not close the session")
        check.expect(h.session.history.contains { $0.r == "FAILED: verify_failed" },
                     "rejected done history")
        check.expect(h.session.notes.contains("验证驳回"), "rejected done reaches notes")
    }

    do {
        let recorder = CapturingRecorder()
        let h = makeLoop(actionEvents(["teleport #1"]), recorder: recorder) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.runner.actions.isEmpty, "parse error injects nothing")
        check.expect(h.session.history.last?.r.hasPrefix("parse_error") == true, "parse error history")
        check.expectEqual(recorder.records.count, 1, "parse error recorded")
        check.expectEqual(h.transport.requests.count, 2, "parse-only reply retries once")
        check.expectEqual(h.transport.requests.last?.temperature, 0, "empty retry uses temperature 0")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "click #2"])) { $0.loop.maxSteps = 1 }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.runner.actions.isEmpty, "stale injects nothing")
        check.expectEqual(h.session.history.last?.r, "FAILED: stale_target", "stale history")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "click #1", "click #1", "click #1", "click #1"]),
                         elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
            $0.loop.maxActionsPerStep = 3
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 3, "action cap")
        check.expectEqual(h.transport.requests.count, 1, "single stream request per step")
    }

    do {
        let recorder = CapturingRecorder()
        let h = makeLoop(actionEvents(["drag 100 200 300 400"]), confirmer: DenyAll(),
                         recorder: recorder) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.runner.actions.isEmpty, "denied drag injects nothing")
        let results = recorder.records.first?.results ?? []
        check.expectEqual(results.first?.status, "denied", "denied result")
        check.expectEqual(h.session.history.last?.r, "DECLINED", "declined history")
    }

    do {
        let h = makeLoop(actionEvents(["drag 100 200 300 400"])) { $0.loop.maxSteps = 1 }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 1, "confirmed drag runs")
        check.expectEqual(h.runner.actions.first?.verb, Verb.drag, "drag verb")
    }

    do {
        let h = makeLoop(actionEvents([])) { $0.loop.maxSteps = 1 }
        _ = await h.loop.run(task: "test", session: h.session)
        let req = h.transport.requests.first
        check.expectEqual(req?.messages.count, 2, "request messages")
        check.expectEqual(req?.messages.first?.role, "system", "request system role")
        check.expectEqual(req?.messages.last?.role, "user", "request user role")
        if case .text(let system)? = req?.messages.first?.content {
            check.expect(system.contains("NO EFFECT"), "system mentions NO EFFECT")
            check.expect(system.contains("dy>0"), "system mentions scroll direction")
            check.expect(system.contains("select #N"), "system mentions select")
            check.expect(system.contains("done \""), "system mentions done")
            check.expect(system.contains("click"), "system mentions caps")
        } else {
            check.expect(false, "system prompt not text")
        }
        if case .parts(let parts)? = req?.messages.last?.content {
            check.expectEqual(parts.count, 2, "user text plus image")
            check.expect(parts.first?.text?.contains("任务：test") == true, "request task")
            check.expect(parts.first?.text?.contains("[elements]") == true, "request elements block")
            check.expect(parts.first?.text?.contains("[history]") == true, "request history block")
            check.expect(parts.first?.text?.contains("[notes]") == true, "request notes block")
            check.expect(parts.last?.imageURL?.url.hasPrefix("data:image/jpeg;base64,") == true,
                         "request image data url")
        } else {
            check.expect(false, "user content not parts")
        }
        check.expectEqual(req?.temperature, 0.1, "request temperature")
        check.expectEqual(req?.topP, 0.9, "request top_p")
        check.expectEqual(req?.maxTokens, 512, "request max_tokens")
        check.expectEqual(req?.stream, true, "request stream")
        check.expectEqual(req?.streamOptions?.includeUsage, true, "request stream_options")
        check.expectEqual(req?.chatTemplateKwargs?.enableThinking, false, "request thinking disabled")
        check.expectEqual(req?.guidedGrammar, ActionsGrammar.ebnf, "request grammar")
        check.expectEqual(h.transport.requests.count, 2, "empty reply retried once")
        check.expectEqual(h.transport.requests.last?.temperature, 0, "retry temperature")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.runner.result = ActionResult.failed("stale_target")
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 1, "stale result stops step")
    }

    do {
        let h = makeLoop(actionEvents([])) { $0.loop.noProgressLimit = 3 }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "empty replies stop the loop")
        check.expectEqual(result.steps, 3, "empty replies counted")
        check.expectEqual(h.transport.requests.count, 6, "each empty step retries once")
        check.expect(h.transport.requests.enumerated().allSatisfy { $0.offset % 2 == 1 ? $0.element.temperature == 0 : true },
                     "empty retry uses temperature 0")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "click #2", "click #3"]),
                         elements: [testElement(1), testElement(2), testElement(3)]) {
            $0.loop.maxSteps = 1
        }
        h.runner.onRun = { _ in h.session.pause(.userInput, at: 0) }
        let resumer = Task { try? await Task.sleep(nanoseconds: 200_000_000); h.session.resume() }
        _ = await h.loop.run(task: "test", session: h.session)
        await resumer.value
        check.expectEqual(h.runner.actions.count, 1, "resume abandons the rest of the step")
        check.expectEqual(h.transport.requests.count, 1, "resume does not resend the step")
    }

    do {
        let h = makeLoop(actionEvents(["focus #1"]), elements: [testElement(1)]) {
            $0.loop.noProgressLimit = 3
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "repeated actions stop the loop")
        check.expectEqual(result.steps, 6, "repeated actions counted")
        check.expect(h.session.notes.contains("重复"), "repeat hint reaches notes")
    }

    do {
        let h = makeLoop(actionEvents([])) {
            $0.loop.noProgressLimit = 3
            $0.loop.maxSteps = 6
        }
        h.transport.scripts = [
            actionEvents(["drag 100 100 200 100"]),
            actionEvents(["drag 300 100 400 100"]),
            actionEvents(["drag 500 100 600 100"]),
            actionEvents(["drag 700 100 800 100"]),
            actionEvents(["drag 900 100 1000 100"]),
            actionEvents(["drag 100 100 200 100"]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted, "drags at different points are distinct intents")
        check.expectEqual(h.runner.actions.count, 6, "distinct drags all run")
    }

    do {
        let h = makeLoop(actionEvents(["drag 100 100 200 100"])) {
            $0.loop.noProgressLimit = 3
            $0.loop.maxSteps = 6
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "same drag repeated stops the loop")
        check.expectEqual(result.steps, 6, "same drag counted")
    }

    do {
        let a = Element(n: 1, pid: 1, role: "textfield", label: "Name", value: "draft",
                        box: [10, 10, 120, 20], center: [70, 20], enabled: true, secure: false, window: "")
        let b = Element(n: 2, pid: 1, role: "textfield", label: "Name", value: "draft.txt",
                        box: [10, 10, 120, 20], center: [70, 20], enabled: true, secure: false, window: "")
        let c = Element(n: 3, pid: 1, role: "textfield", label: "Name", value: "draft.txt",
                        box: [10, 10, 120, 20], center: [70, 20], enabled: true, secure: false, window: "")
        let h = makeLoop(actionEvents([]), elements: []) { $0.loop.noProgressLimit = 3; $0.loop.maxSteps = 6 }
        h.elements.tables = [testTable([a]), testTable([b]), testTable([c])]
        h.transport.scripts = [
            actionEvents(["type #1 \"q4-report\""]),
            actionEvents(["type #2 \"q4-report\""]),
            actionEvents(["type #3 \"q4-report\""]),
        ]
        h.source.changedSince = false
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress,
                          "same intent across renumbered elements stops the loop")
        check.expectEqual(result.steps, 3, "same intent counted once per step")
    }

    do {
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.runner.result = ActionResult.failed("element_disabled")
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.session.notes.contains("cmd+↑"), "disabled element hint reaches notes")
    }

    do {
        let h = makeLoop(actionEvents([]), elements: [testElement(1)]) { $0.loop.maxSteps = 3 }
        h.transport.scripts = [
            actionEvents(["click #1"]),
            actionEvents(["done \"ok\""]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "done in a later step")
        check.expectEqual(h.transport.verifyCalls, 1, "later done verifies once")
        let request = h.transport.verifyRequests.first
        check.expectEqual(request?.temperature, 0, "verify temperature")
        check.expectEqual(request?.maxTokens, 64, "verify max_tokens")
        check.expectEqual(request?.guidedGrammar, ActionsGrammar.verifyEBNF, "verify grammar")
        check.expectEqual(request?.chatTemplateKwargs?.enableThinking, false, "verify thinking disabled")
        check.expectNil(request?.stream, "verify is non-streaming")
        check.expectEqual(request?.messages.count, 1, "verify single message")
        if case .parts(let parts)? = request?.messages.first?.content {
            check.expectEqual(parts.count, 3, "verify text plus before and after")
            check.expect(parts.filter { $0.type == "image_url" }.count == 2, "verify two images")
            check.expect(parts.first?.text?.contains("click #1 left 1") == true,
                         "verify carries earlier actions")
        } else {
            check.expect(false, "verify content not parts")
        }
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]), elements: [testElement(1)])
        h.transport.verifyResult = CompletionResult(text: "unknown \"not sure\"")
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "unknown verdict is fail-open")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]), elements: [testElement(1)])
        h.transport.verifyResult = CompletionResult(text: "garbage")
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "unparsable verify is fail-open")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]), elements: [testElement(1)])
        h.transport.verifyError = InferenceError(status: 503, code: "model_not_ready",
                                                 message: "not ready", retryable: true)
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done, "verify request failure is fail-open")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 10
        }
        h.transport.scripts = Array(repeating: actionEvents(["click #1", "done \"x\""]), count: 10)
        h.transport.verifyResult = CompletionResult(text: "reject \"not saved\"")
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.failed, "repeated verify rejections fail fast")
        check.expectEqual(result.steps, 3, "three rejections stop the run")
        check.expect(result.reason.contains("rejected"), "rejection reason")
    }

    do {
        let h = makeLoop(actionEvents(["click #1", "done \"x\""]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.transport.verifyResult = CompletionResult(text: "reject \"not exported\"")
        _ = await h.loop.run(task: "修改 xlsx 文件", session: h.session)
        check.expect(h.session.notes.contains("export front document"),
                     "xlsx rejection hint explains Numbers export")
    }

    do {
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.session.history.last?.a, "click #1 left 1 [button \"OK\" @20,20]",
                          "history carries the element label")
        check.expectEqual(h.session.history.last?.r, "ok", "successful history result")
    }

    do {
        let h = makeLoop(actionEvents(["say \"已到登录页\""])) { $0.loop.maxSteps = 1 }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.session.notes, "已到登录页", "say updates notes")
    }

    do {
        let h = makeLoop(actionEvents(["say \"还在想\""])) {
            $0.loop.noProgressLimit = 3
            $0.loop.maxSteps = 10
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "say-only replies stop the loop")
        check.expectEqual(result.steps, 3, "say-only steps counted as silent")
    }

    do {
        let h = makeLoop(actionEvents(["say \"还在想\""])) { $0.loop.maxSteps = 2 }
        h.transport.scripts = [actionEvents(["say \"还在想\""]), actionEvents(["wait 1"])]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted, "say-only hint keeps loop running")
        check.expect(h.session.notes.contains("下一步必须直接输出一个界面动作"),
                     "say-only step prepends action-required hint")
        check.expect(h.session.notes.contains("还在想"), "say-only hint keeps model note")
    }

    do {
        let a = Element(n: 1, pid: 1, role: "button", label: "A", value: "", box: [10, 10, 20, 20],
                        center: [20, 20], enabled: true, secure: false, window: "")
        let b = Element(n: 2, pid: 1, role: "button", label: "B", value: "", box: [40, 10, 20, 20],
                        center: [50, 20], enabled: true, secure: false, window: "")
        let h = makeLoop(actionEvents(["click #1"]), elements: [a, b]) {
            $0.loop.noProgressLimit = 2
            $0.loop.maxSteps = 5
        }
        h.transport.scripts = [
            actionEvents(["click #1"]), actionEvents(["click #2"]),
            actionEvents(["click #1"]), actionEvents(["click #2"]),
            actionEvents(["click #1"]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted, "alternating hint keeps loop running")
        check.expect(h.session.notes.contains("动作在两个操作之间交替重复"),
                     "alternating actions prepend cycle hint")
    }

    do {
        let h = makeLoop(actionEvents(["fail \"无法继续\""])) { $0.loop.maxSteps = 1 }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.failed, "fail action outcome")
        check.expectEqual(result.reason, "无法继续", "fail action reason")
        check.expectEqual(h.session.status, SessionStatus.failed, "fail action status")
    }

    do {
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.source.changedSince = false
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.session.history.last?.r.contains("NO EFFECT: screen did not change") == true,
                     "no effect is annotated")
    }

    do {
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 10
            $0.loop.noProgressLimit = 2
        }
        h.source.changedSince = false
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "no effect stops the loop")
        check.expect(result.reason.contains("no effect"), "no effect reason")
        check.expectEqual(result.steps, 2, "no effect steps")
    }

    do {
        let h = makeLoop(actionEvents(["scroll #1 -500"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 10
            $0.loop.noProgressLimit = 2
        }
        h.source.changedSince = true
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress, "scroll with unchanged layout stops the loop")
        check.expect(result.reason.contains("no effect"), "scroll no effect reason")
        check.expectEqual(result.steps, 2, "scroll no effect steps")
        check.expect(h.session.history.last?.r.contains("NO EFFECT: screen did not change") == true,
                     "scroll no effect ignores dynamic pixel changes")
    }

    do {
        let moved = Element(n: 1, pid: 1, role: "button", label: "OK", value: "",
                            box: [10, 40, 20, 20], center: [20, 60], enabled: true, secure: false, window: "")
        let h = makeLoop(actionEvents(["scroll #1 500"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        h.source.changedSince = false
        h.elements.tables = [testTable([testElement(1)]), testTable([moved])]
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(h.session.history.last?.r.contains("NO EFFECT") != true,
                     "scroll with moved layout counts as effect")
    }

    do {
        let h = makeLoop(actionEvents([]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 3
            $0.loop.noProgressLimit = 2
        }
        h.transport.scripts = [
            actionEvents(["scroll #1 500"]),
            actionEvents(["scroll #1 -500"]),
            actionEvents(["scroll #1 500"]),
        ]
        h.source.changedSince = false
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted, "opposite scrolls are distinct attempts")
        check.expectEqual(result.steps, 3, "scroll direction breaks the no-effect streak")
    }

    do {
        let h = makeLoop(actionEvents(["open \"Safari\"", "click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 1, "open ends the step")
        check.expectEqual(h.runner.actions.first?.verb, Verb.open, "open ran first")
    }

    do {
        let h = makeLoop(actionEvents(["wait 100", "click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 1, "wait ends the step")
        check.expectEqual(h.runner.actions.first?.verb, Verb.wait, "wait ran first")
    }

    do {
        let h = makeLoop([.model("qwen4"), .content("click #1\ndone \"x\""),
                          .finish("length"), .done], elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.count, 1, "length truncation drops the partial tail")
        check.expect(result.outcome != .done, "length truncation does not complete")
    }

    do {
        let recorder = CapturingRecorder()
        let h = makeLoop([.model("qwen4"), .content("click #1\n"),
                          .error(InferenceErrorPayload(message: "boom", type: "timeout_error",
                                                       code: "upstream_timeout")),
                          .done], elements: [testElement(1)], recorder: recorder) {
            $0.loop.maxSteps = 1
        }
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(recorder.records.count, 1, "stream error still records the step")
        check.expectEqual(recorder.records.first?.actions, ["click #1 left 1"],
                          "stream error keeps executed actions")
        check.expectEqual(h.session.history.last?.r, "FAILED: stream_error",
                          "stream error history")
    }

    do {
        let h = makeLoop(actionEvents([])) {
            $0.loop.noProgressLimit = 2
            $0.loop.maxSteps = 5
        }
        let drag = "drag 620 570 730 480 850 480 960 570"
        h.transport.scripts = [
            actionEvents([drag, "wait 100"]),
            actionEvents(["wait 100"]),
            actionEvents([drag, "wait 100"]),
            actionEvents(["wait 100"]),
            actionEvents([drag, "wait 100"]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "wait-interleaved drags stay one repeated intent")
        check.expect(h.session.notes.contains("禁止原样重发"),
                     "repeat hint forbids resending the same action")
        check.expect(h.session.history.contains { $0.r.hasPrefix("BLOCKED: duplicate action") },
                     "repeat beyond the limit is blocked")
        let dragRuns = h.runner.actions.filter { $0.verb == Verb.drag }.count
        check.expectEqual(dragRuns, 2, "wait-interleaved duplicate drag stopped after threshold")
    }

    do {
        let h = makeLoop(actionEvents([])) {
            $0.loop.noProgressLimit = 3
            $0.loop.maxSteps = 5
        }
        let repeated = "drag 100 100 200 200"
        let changed = "drag 300 300 400 400"
        h.transport.scripts = [
            actionEvents([repeated]),
            actionEvents([repeated]),
            actionEvents([repeated]),
            actionEvents([repeated]),
            actionEvents([changed]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "blocked duplicate does not stop a changed action")
        check.expectEqual(h.runner.actions.count, 4,
                          "duplicate action is not injected but changed action is")
        check.expectEqual(h.runner.actions.last?.line, changed, "changed drag runs")
        check.expect(h.session.history.contains {
            $0.r.hasPrefix("BLOCKED: duplicate action")
                && $0.a.contains(repeated)
        }, "blocked duplicate records a non-ok history result")
        check.expectEqual(h.session.history.last?.r, "ok", "changed action succeeds")
    }

    do {
        let h = makeLoop(actionEvents(["wait 100"])) {
            $0.loop.noProgressLimit = 3
            $0.loop.maxSteps = 10
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress,
                          "pure waits still stop as no_progress")
        check.expectEqual(result.steps, 6, "pure waits counted under the repeat rule")
        check.expectEqual(result.reason, "repeated actions", "pure wait reason")
        check.expect(h.session.notes.contains("禁止原样重发"),
                     "pure wait hint forbids resending")
    }

    do {
        let h = makeLoop(actionEvents(["press z"])) {
            $0.loop.noProgressLimit = 2
            $0.loop.maxSteps = 10
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress,
                          "repeated undo presses are bounded and stop")
        check.expectEqual(result.steps, 4, "repeated undo counted")
        check.expectEqual(h.runner.actions.count, 2,
                          "repeated undo runs only up to the limit before blocking")
        check.expect(h.session.history.contains { $0.r.hasPrefix("BLOCKED: duplicate action") },
                     "repeated undo records a blocked history result")
    }

    do {
        let a = Element(n: 1, pid: 1, role: "button", label: "A", value: "", box: [10, 10, 20, 20],
                        center: [20, 20], enabled: true, secure: false, window: "")
        let b = Element(n: 2, pid: 1, role: "button", label: "B", value: "", box: [40, 10, 20, 20],
                        center: [50, 20], enabled: true, secure: false, window: "")
        let h = makeLoop(actionEvents([]), elements: [a, b]) {
            $0.loop.noProgressLimit = 2
            $0.loop.maxSteps = 3
        }
        h.transport.scripts = [
            actionEvents(["click #1"]),
            actionEvents(["click #2"]),
            actionEvents(["click #1"]),
        ]
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "changing target is not treated as a duplicate")
        check.expectEqual(h.runner.actions.count, 3, "distinct clicks all run")
        check.expect(!h.session.history.contains { $0.r.hasPrefix("BLOCKED") },
                     "distinct clicks are never blocked")
    }

    do {
        let a = Element(n: 1, pid: 1, role: "button", label: "A", value: "", box: [10, 10, 20, 20],
                        center: [20, 20], enabled: true, secure: false, window: "")
        let b = Element(n: 2, pid: 1, role: "button", label: "B", value: "", box: [40, 10, 20, 20],
                        center: [50, 20], enabled: true, secure: false, window: "")
        let h = makeLoop(actionEvents([]), elements: [a, b]) {
            $0.loop.noProgressLimit = 2
            $0.loop.maxSteps = 8
        }
        h.transport.scripts = (0..<8).map { index in
            actionEvents([index % 2 == 0 ? "click #1" : "click #2"])
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.noProgress,
                          "alternating actions are blocked and stop early")
        check.expectEqual(result.steps, 6, "alternating repeats counted")
        check.expectEqual(h.runner.actions.count, 4,
                          "alternating repeats run only until the limit")
        check.expect(h.session.history.contains { $0.r.hasPrefix("BLOCKED") },
                     "alternating repeat records a blocked result")
        check.expect(h.session.notes.contains("动作在两个操作之间交替重复"),
                     "alternating hint still reaches notes")
    }

    do {
        var calls = 0
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)],
                         configure: {
            $0.loop.maxSteps = 1
        }, stepObservation: {
            calls += 1
            return "游戏事件：落水，剩余生命 4"
        })
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(calls, 1, "observation hook called once per step")
        let text = userText(h.transport.requests.first)
        check.expect(text.contains("[notes]"), "observation prompt has notes block")
        check.expect(text.contains("观察：游戏事件：落水，剩余生命 4"),
                     "observation appears in step prompt notes")
        check.expect(h.session.notes.contains("观察：游戏事件：落水，剩余生命 4"),
                     "observation stored in session notes")
    }

    do {
        var calls = 0
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)],
                         configure: {
            $0.loop.maxSteps = 1
        }, stepObservation: {
            calls += 1
            return nil
        })
        h.session.set(notes: "已有备注")
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(calls, 1, "empty observation hook still called once")
        check.expectEqual(h.session.notes, "已有备注", "nil observation leaves notes untouched")
        check.expect(!userText(h.transport.requests.first).contains("观察："),
                     "nil observation adds nothing to prompt")
    }

    do {
        let h = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)],
                         configure: {
            $0.loop.maxSteps = 1
        }, stepObservation: { "  \n\t " })
        _ = await h.loop.run(task: "test", session: h.session)
        check.expect(!h.session.notes.contains("观察："), "blank observation is ignored")
    }

    do {
        var observations = ["游戏事件：落水", "游戏事件：完成一笔"]
        var calls = 0
        let h = makeLoop(actionEvents([]), elements: [testElement(1), testElement(2)],
                         configure: {
            $0.loop.maxSteps = 2
        }, stepObservation: {
            calls += 1
            return observations.isEmpty ? nil : observations.removeFirst()
        })
        h.transport.scripts = [
            actionEvents(["click #1"]),
            actionEvents(["click #2"]),
        ]
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(calls, 2, "observation hook called once per step across steps")
        check.expectEqual(h.transport.requests.count, 2, "two steps sent two prompts")
        let first = userText(h.transport.requests.first)
        let second = userText(h.transport.requests.last)
        check.expect(first.contains("观察：游戏事件：落水"), "first step observation")
        check.expect(second.contains("观察：游戏事件：完成一笔"), "second step observation")
        check.expect(!second.contains("观察：游戏事件：完成一笔；观察：游戏事件：完成一笔"),
                     "repeated hook text does not duplicate in one step")
    }

    do {
        var calls = 0
        let h = makeLoop(actionEvents(["teleport #1"]),
                         configure: {
            $0.loop.maxSteps = 1
        }, stepObservation: {
            calls += 1
            return "游戏事件：go"
        })
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.transport.requests.count, 2, "parse retry still sends two requests")
        check.expectEqual(calls, 1, "observation hook not called again on retry")
        check.expect(userText(h.transport.requests.first).contains("观察：游戏事件：go"),
                     "retry keeps the observation from the step prompt")
    }

    do {
        guard let oldJPEG = driftTestJPEG(width: 640, height: 400, dx: 0, dy: 0),
              let newJPEG = driftTestJPEG(width: 640, height: 400, dx: 24, dy: -12)
        else {
            check.expect(false, "drift loop fixture encoding failed")
            return
        }
        func driftFrame(seq: UInt32, ts: Double, jpeg: Data, hash: String) -> Frame {
            Frame(seq: seq, ts: ts, width: 640, height: 400,
                  display: DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 640, heightPt: 400, scale: 1),
                  changedRect: [0, 0, 640, 400], heartbeat: false, jpeg: jpeg, hash: hash)
        }
        let oldFrame = driftFrame(seq: 1, ts: 1, jpeg: oldJPEG, hash: "old")
        let freshFrame = driftFrame(seq: 2, ts: 2, jpeg: newJPEG, hash: "new")

        let recorder = CapturingRecorder()
        let h = makeLoop(actionEvents(["drag 100 200 300 250 400 320"]), recorder: recorder) {
            $0.loop.maxSteps = 1
            $0.loop.driftCompensation = true
        }
        var events: [String] = []
        h.loop.onEvent = { events.append($0) }
        h.source.frame = oldFrame
        h.source.queued = [freshFrame]
        _ = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(h.runner.actions.first?.line, "drag 124 188 324 238 424 308",
                          "drift shifts all drag points before running")
        check.expectEqual(recorder.records.first?.actions, ["drag 124 188 324 238 424 308"],
                          "drift logs the shifted action line")
        check.expect(events.contains { $0.hasPrefix("drift: dx=24 dy=-12 applied") },
                     "drift applied event emitted")

        let off = makeLoop(actionEvents(["drag 100 200 300 250 400 320"])) {
            $0.loop.maxSteps = 1
        }
        var offEvents: [String] = []
        off.loop.onEvent = { offEvents.append($0) }
        off.source.frame = oldFrame
        off.source.queued = [freshFrame]
        _ = await off.loop.run(task: "test", session: off.session)
        check.expectEqual(off.runner.actions.first?.line, "drag 100 200 300 250 400 320",
                          "drift off keeps action unchanged")
        check.expect(!offEvents.contains { $0.hasPrefix("drift:") }, "drift off emits no drift event")
        check.expectEqual(off.source.queued.count, 1, "drift off skips the fresh frame lookup")

        let press = makeLoop(actionEvents(["press a"])) {
            $0.loop.maxSteps = 1
            $0.loop.driftCompensation = true
        }
        var pressEvents: [String] = []
        press.loop.onEvent = { pressEvents.append($0) }
        press.source.frame = oldFrame
        press.source.queued = [freshFrame]
        _ = await press.loop.run(task: "test", session: press.session)
        check.expectEqual(press.runner.actions.first?.line, "press a",
                          "drift leaves non-coordinate action unchanged")
        check.expect(!pressEvents.contains { $0.hasPrefix("drift:") },
                     "drift non-coordinate action skips compensation")

        let element = makeLoop(actionEvents(["click #1"]), elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
            $0.loop.driftCompensation = true
        }
        var elementEvents: [String] = []
        element.loop.onEvent = { elementEvents.append($0) }
        element.source.frame = oldFrame
        element.source.queued = [freshFrame]
        _ = await element.loop.run(task: "test", session: element.session)
        check.expectEqual(element.runner.actions.first?.line, "click #1 left 1",
                          "drift leaves element target unchanged")
        check.expect(!elementEvents.contains { $0.hasPrefix("drift:") },
                     "drift element target skips compensation")
    }

    do {
        let h = makeLoop(actionEvents(["click #1",
                                       "done \"结算画面显示：未过关 · 140/1000，结果：落水过多，落水5次，本次运行结束。\""]),
                         elements: [testElement(1)]) {
            $0.loop.maxSteps = 1
        }
        var events: [String] = []
        h.loop.onEvent = { events.append($0) }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "done guard rejects negative done")
        check.expect(h.session.status != .done, "done guard does not close the session")
        check.expect(h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "done guard history is FAILED: rejected_done")
        check.expect(h.session.notes.contains("结论自相矛盾"), "done guard prepends hint")
        check.expect(h.session.notes.contains("未过关"), "done guard hint carries matched term")
        check.expectEqual(h.transport.verifyCalls, 0, "done guard rejects before verify")
        check.expect(events.contains { $0.contains("done guard: rejected") },
                     "done guard emits log event")
    }

    do {
        let h = makeLoop(actionEvents(["done \"未过关\""])) {
            $0.loop.maxSteps = 10
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.failed,
                          "repeated done guard rejections fail")
        check.expectEqual(result.steps, 3, "done guard limit uses no_progress_limit")
        check.expectEqual(result.reason, "done rejected 3 times", "done guard failure reason")
        check.expectEqual(h.session.status, SessionStatus.failed, "done guard failure status")
        check.expectEqual(h.transport.verifyCalls, 0, "done guard never verifies negative done")
    }

    do {
        let h = makeLoop(actionEvents(["done \"未达标\""])) {
            $0.loop.verifyBeforeDone = false
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "done guard works with verify disabled")
        check.expect(h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "done guard history with verify disabled")
        check.expectEqual(h.transport.verifyCalls, 0, "done guard skips verify when disabled")
    }

    do {
        let h = makeLoop(actionEvents(["done \"已导出成功，全部完成\""])) {
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done,
                          "positive done is not guarded")
        check.expectEqual(h.transport.verifyCalls, 1, "positive done still verifies")
    }

    do {
        let h = makeLoop(actionEvents(["done \"游戏已结束，结算画面显示：得分 45/300，正确率 1/5，最高关 L1，选择中位用时 8.13 秒，指针跟踪 0%。5 轮已全部完成。\""])) {
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "看到结算画面就停下", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "settlement done guard rejects unmet game result")
        check.expect(h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "settlement done guard history is FAILED: rejected_done")
        check.expect(h.session.notes.contains("游戏已结束"),
                     "settlement done guard hint carries matched term")
        check.expectEqual(h.transport.verifyCalls, 0,
                          "settlement done guard rejects before verify")
    }

    do {
        let h = makeLoop(actionEvents(["done \"已到达终点，得分 702/1000\""])) {
            $0.loop.verifyBeforeDone = false
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done,
                          "score done with completion evidence passes")
        check.expectEqual(h.transport.verifyCalls, 0,
                          "score done does not force verify when verify is disabled")
        check.expect(!h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "score done with completion evidence is not guarded")
    }

    do {
        let h = makeLoop(actionEvents(["done \"已过关，得分 702/1000\""])) {
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done,
                          "score done with pass marker and verify ok passes")
        check.expectEqual(h.transport.verifyCalls, 1,
                          "score done still follows normal verify flow")
        check.expect(!h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "score done with pass marker is not guarded")
    }

    do {
        let h = makeLoop(actionEvents(["done \"正确率 5/5\""])) {
            $0.loop.verifyBeforeDone = false
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.done,
                          "accuracy metric done with ok evidence passes")
        check.expectEqual(h.transport.verifyCalls, 1,
                          "accuracy metric done verifies even when verify is disabled")
    }

    do {
        let h = makeLoop(actionEvents(["done \"正确率 5/5\""])) {
            $0.loop.verifyBeforeDone = false
            $0.loop.maxSteps = 1
        }
        h.transport.verifyResult = CompletionResult(text: "unknown \"无法确认\"")
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "accuracy metric done with unknown verdict is rejected")
        check.expect(h.session.history.contains { $0.r == "FAILED: verify_failed" },
                     "accuracy metric done unknown history is FAILED: verify_failed")
        check.expect(h.session.notes.contains("结果指标缺少明确成功证据"),
                     "accuracy metric done unknown prepends evidence hint")
        check.expect(h.session.notes.contains("验证驳回"),
                     "accuracy metric done unknown uses verify rejection note")
        check.expectEqual(h.transport.verifyCalls, 1,
                          "accuracy metric done unknown sends one verify request")
    }

    do {
        let h = makeLoop(actionEvents(["done \"正确率 1/5，全部完成\""])) {
            $0.loop.maxSteps = 1
        }
        let result = await h.loop.run(task: "test", session: h.session)
        check.expectEqual(result.outcome, Loop.Outcome.exhausted,
                          "unmet accuracy done is rejected by guard")
        check.expect(h.session.history.contains { $0.r == "FAILED: rejected_done" },
                     "unmet accuracy done history is FAILED: rejected_done")
        check.expect(h.session.notes.contains("正确率 1/5"),
                     "unmet accuracy done hint carries matched term")
        check.expectEqual(h.transport.verifyCalls, 0,
                          "unmet accuracy done rejects before verify")
    }

    do {
        let s = SessionState(id: "s_pause", task: "t")
        s.set(status: .running)
        s.pause(.userInput, at: 10)
        check.expectEqual(s.status, SessionStatus.paused, "pause status")
        check.expect(!s.canResume(now: 10.3, hold: 1), "early esc does not resume")
        check.expect(s.canResume(now: 11.2, hold: 1), "esc after hold resumes")
        s.resume()
        check.expectEqual(s.status, SessionStatus.running, "resume status")
        check.expect(!s.canResume(now: 99, hold: 1), "running session has nothing to resume")
        s.pause(.screenLocked)
        check.expect(!s.canResume(now: 1e9, hold: 1), "pause without a timestamp never resumes")
    }
}
