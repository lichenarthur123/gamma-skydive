import Foundation

public protocol FrameSource: AnyObject {
    func latest(after ts: Double, waitMs: Int) -> Frame?
    /// True when the screen changed at or after `ts`; used for the NO EFFECT check.
    func changed(since ts: Double) -> Bool
    func markAction(at ts: Double)
    func quietFor(ms: Int) -> Bool
    func stop()
}

public protocol ElementSource: AnyObject {
    func build(frame: Frame) -> ElementTable
}

public protocol ModelTransport: AnyObject {
    func stream(_ request: ChatRequest) -> AsyncThrowingStream<CompletionEvent, Error>
    func complete(_ request: ChatRequest) async throws -> CompletionResult
    func cancel()
}

public protocol ActionRunner: AnyObject {
    func run(_ action: Action, frame: Frame, table: ElementTable) async -> ActionResult
    func releaseHeld()
}

public protocol Confirmer {
    func confirm(_ prompt: String) async -> Bool
}

public struct AlwaysAllowConfirmer: Confirmer {
    public init() {}
    public func confirm(_ prompt: String) async -> Bool { true }
}

public struct AlwaysDenyConfirmer: Confirmer {
    public init() {}
    public func confirm(_ prompt: String) async -> Bool { false }
}

private final class StepContext {
    let session: SessionState
    let step: Int
    let task: String
    let frame: Frame
    let table: ElementTable
    let token: UUID
    var request: ChatRequest
    var model = ""
    var usage: ChatUsage?
    var results: [ActionResult] = []
    var executedLines: [String] = []
    var executedIntents: [String] = []
    var attemptedIntents: [String] = []
    var sessionActions: [String]
    var executedAny = false
    var actionIndex = 0
    var sawValidLine = false
    var sawMeaningfulAction = false
    var sawNeutralAction = false
    var stopActions = false
    var pendingDone: Action?
    var terminalFail: Action?
    var stepActionTS: Double = -1
    var stepTouchesScreen = false
    var stepScrolls = 0
    var stepOtherScreenVerbs = 0
    var textFocusActions = 0
    var otherScreenActions = 0
    var lastActionFrame: Frame?
    var lastActionTS: Double
    var stepStart: Double = 0
    var firstEventAt: Double?
    var firstContentAt: Double?
    var endAt: Double = 0
    var finishReason: String?
    var streamFailed = false

    init(session: SessionState, step: Int, task: String, frame: Frame, table: ElementTable,
         token: UUID, request: ChatRequest, sessionActions: [String],
         lastActionFrame: Frame?, lastActionTS: Double)
    {
        self.session = session
        self.step = step
        self.task = task
        self.frame = frame
        self.table = table
        self.token = token
        self.request = request
        self.sessionActions = sessionActions
        self.lastActionFrame = lastActionFrame
        self.lastActionTS = lastActionTS
    }
}

private enum PointRefineOutcome: Sendable {
    case refined(Point)
    case keep
    case skipped(String)
}

public final class Loop {
    public enum Outcome: String, Sendable {
        case done, failed, stopped, noProgress = "no_progress", exhausted
    }

    public struct TaskResult: Sendable {
        public var outcome: Outcome
        public var steps: Int
        public var reason: String

        public init(outcome: Outcome, steps: Int, reason: String) {
            self.outcome = outcome
            self.steps = steps
            self.reason = reason
        }
    }

    public struct Deps {
        public var config: Config
        public var clock: SessionClock
        public var source: FrameSource
        public var elements: ElementSource
        public var transport: ModelTransport
        public var runner: ActionRunner
        public var confirmer: Confirmer
        public var recorder: Recorder
        public var caps: Set<Verb>
        public var knownApps: Set<String>
        /// Optional once-per-step observation source (e.g. arena event log
        /// deltas). A non-empty return is prepended to session notes before the
        /// step prompt is built.
        public var stepObservation: (() -> String?)?

        public init(config: Config, clock: SessionClock, source: FrameSource, elements: ElementSource,
                    transport: ModelTransport, runner: ActionRunner, confirmer: Confirmer,
                    recorder: Recorder, caps: Set<Verb>, knownApps: Set<String>,
                    stepObservation: (() -> String?)? = nil)
        {
            self.config = config
            self.clock = clock
            self.source = source
            self.elements = elements
            self.transport = transport
            self.runner = runner
            self.confirmer = confirmer
            self.recorder = recorder
            self.caps = caps
            self.knownApps = knownApps
            self.stepObservation = stepObservation
        }
    }

    private enum ProcessOutcome {
        case proceed
        case stopStream
        case finish(TaskResult)
    }

    public let deps: Deps
    public var onEvent: ((String) -> Void)?

    private var clicks: [Double] = []

    private struct RepeatGuardState {
        var lastSignature = ""
        var lastIntents: [String] = []
        var prevSignature = ""
        var prevIntents: [String] = []
        var sameCount = 0
        var cycleCount = 0
    }

    private var repeats = RepeatGuardState()

    public init(deps: Deps) {
        self.deps = deps
    }

    public func run(task: String, session: SessionState) async -> TaskResult {
        session.set(status: .running)
        repeats = RepeatGuardState()
        var lastActionTS: Double = -1
        let navigationHint = "可用键盘路径：cmd+↑ 回上一层文件夹，cmd+shift+g 输入路径前往，cmd+a 全选，cmd+c / cmd+v 复制粘贴。"
        let strategyHint = "连续多步动作都没有让界面发生变化，继续同一做法不会有效：禁止重复相同的动词或按键组合，不要原样重发也不要只改数字坐标；下一步必须换一种完全不同的做法，可改用元素编号点击、按截图坐标点击、菜单栏菜单、其他快捷键或终端命令。"
        var navigationHinted = false
        var silentSteps = 0
        var sessionActions: [String] = []
        var lastActionFrame: Frame?
        var blockedDones = 0
        var noEffectSteps = 0
        var lastNoEffectSignature = ""
        var anyNoEffectSteps = 0
        var anyNoEffectHinted = false
        var strategyEscapeOffered = false
        var neutralSteps = 0

        for step in 0..<deps.config.loop.maxSteps {
            if session.status == .stopping { return TaskResult(outcome: .stopped, steps: step, reason: "stopped") }
            if !(await waitWhilePaused(session: session, token: session.generation)) {
                return TaskResult(outcome: .stopped, steps: step, reason: "stopped")
            }
            session.set(step: step)

            guard let frame = deps.source.latest(after: lastActionTS, waitMs: 1000) else {
                emit("no_frame")
                try? await Task.sleep(nanoseconds: 200_000_000)
                continue
            }

            let table = deps.elements.build(frame: frame)
            if let title = table.elements.first(where: { !$0.window.isEmpty })?.window, !title.isEmpty {
                let tag = "当前窗口：\(title)"
                if !session.notes.contains(tag) { prepend(tag, to: session) }
            }
            if let observation = deps.stepObservation?() {
                let trimmed = observation.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { prepend("观察：\(trimmed)", to: session) }
            }
            let token = session.generation
            let baseRequest = PromptBuilder.stepRequest(
                task: task,
                caps: deps.caps.map(\.rawValue).sorted(),
                elements: table.wireLines,
                history: session.history,
                notes: session.notes,
                image: frame.jpeg,
                prompt: deps.config.prompt)
            let ctx = StepContext(session: session, step: step, task: task, frame: frame,
                                  table: table, token: token, request: baseRequest,
                                  sessionActions: sessionActions, lastActionFrame: lastActionFrame,
                                  lastActionTS: lastActionTS)
            ctx.stepStart = deps.clock.now()
            emit("step \(step) frame \(frame.id) elements \(table.elements.count)")

            var isRetry = false
            while true {
                var attemptRequest = baseRequest
                if isRetry { attemptRequest.temperature = 0 }
                ctx.request = attemptRequest
                var lineBuffer = CompletionLineBuffer()
                ctx.finishReason = nil

                do {
                    eventLoop: for try await event in deps.transport.stream(attemptRequest) {
                        if !session.isCurrent(token) {
                            deps.transport.cancel()
                            return TaskResult(outcome: .stopped, steps: step, reason: "stopped")
                        }
                        let now = deps.clock.now()
                        if ctx.firstEventAt == nil { ctx.firstEventAt = now }
                        switch event {
                        case .model(let name):
                            if !name.isEmpty { ctx.model = name }
                        case .usage(let usage):
                            ctx.usage = usage
                        case .finish(let reason):
                            ctx.finishReason = reason
                        case .content(let text):
                            if ctx.firstContentAt == nil { ctx.firstContentAt = now }
                            for line in lineBuffer.feed(text) {
                                let outcome = await handleLine(line, context: ctx)
                                switch outcome {
                                case .proceed:
                                    break
                                case .stopStream:
                                    ctx.stopActions = true
                                    break eventLoop
                                case .finish(let result):
                                    deps.transport.cancel()
                                    return result
                                }
                            }
                            if ctx.stopActions { break eventLoop }
                        case .error(let payload):
                            throw InferenceError.stream(payload)
                        case .done:
                            break eventLoop
                        }
                        if ctx.stopActions { break eventLoop }
                    }
                } catch {
                    emit("stream error: \(error)")
                    session.append(history: HistoryItem(a: "", r: "FAILED: stream_error"))
                    ctx.streamFailed = true
                    if ctx.executedAny {
                        try? await Task.sleep(nanoseconds: 200_000_000)
                    }
                }

                if !ctx.stopActions, ctx.pendingDone == nil, ctx.terminalFail == nil, !ctx.streamFailed {
                    let tail = lineBuffer.finish(finishReason: ctx.finishReason)
                    for line in tail {
                        let outcome = await handleLine(line, context: ctx)
                        switch outcome {
                        case .proceed:
                            break
                        case .stopStream:
                            ctx.stopActions = true
                        case .finish(let result):
                            deps.transport.cancel()
                            return result
                        }
                        if ctx.stopActions { break }
                    }
                }
                ctx.endAt = deps.clock.now()
                if ctx.firstContentAt == nil { ctx.firstContentAt = ctx.endAt }

                if !ctx.sawValidLine, !ctx.executedAny, !ctx.stopActions,
                   ctx.pendingDone == nil, ctx.terminalFail == nil, !ctx.streamFailed, !isRetry
                {
                    isRetry = true
                    emit("empty reply: retrying with temperature 0")
                    continue
                }
                break
            }

            lastActionFrame = ctx.lastActionFrame
            lastActionTS = ctx.lastActionTS
            sessionActions = ctx.sessionActions

            if let done = ctx.pendingDone {
                var rejected = false
                var guardRejected = false
                if let negative = DoneGuard.negativeConclusion(in: done.text) {
                    emit("done guard: rejected (\(negative))")
                    session.append(history: HistoryItem(a: historyAction(done, table: table),
                                                        r: "FAILED: rejected_done"))
                    prepend("结论自相矛盾：done 文本显示任务未达成（\(negative)）。若确实未成功请输出 fail \"原因\"；若还能补救请继续动作，不要输出 done。",
                            to: session)
                    rejected = true
                    guardRejected = true
                    blockedDones += 1
                } else if deps.config.loop.verifyBeforeDone {
                    deps.source.markAction(at: deps.clock.now())
                    let after = deps.source.latest(after: deps.clock.now(), waitMs: 800) ?? frame
                    let before = ctx.lastActionFrame ?? frame
                    let actions = ctx.sessionActions.isEmpty
                        ? ctx.executedLines
                        : Array(ctx.sessionActions.suffix(24))
                    var verdict: VerifyVerdict?
                    let request = PromptBuilder.verifyRequest(
                        task: task, actions: actions, before: before.jpeg, after: after.jpeg,
                        maxTokens: deps.config.prompt.verifyMaxTokens)
                    do {
                        let response = try await deps.transport.complete(request)
                        verdict = VerifyParser.parse(response.text)
                        switch verdict {
                        case .none:
                            emit("verify skipped: no verdict")
                        case .some(.ok(_)):
                            emit("verify ok")
                        case .some(.reject(let reason)):
                            emit("verify failed: \(reason)")
                        case .some(.unknown(_)):
                            emit("verify skipped: no verdict")
                        }
                    } catch {
                        emit("verify error: \(error)")
                        emit("verify skipped: request failed")
                        verdict = nil
                    }
                    if case .reject(let reason)? = verdict {
                        session.append(history: HistoryItem(a: historyAction(done, table: table),
                                                            r: "FAILED: verify_failed"))
                        let lowerTask = task.lowercased()
                        let exportHint = lowerTask.contains("xlsx") || lowerTask.contains("excel")
                            ? "；Numbers 表格改动不会自动写回 .xlsx，cmd+s 无效：请 open \"终端\" 后在终端执行 osascript -e 'tell application \"Numbers Creator Studio\" to export front document to POSIX file \"/完整路径/文件名.xlsx\" as Microsoft Excel' 导出覆盖"
                            : ""
                        prepend("验证驳回：\(reason)。请执行未完成的下一步动作，不要再次输出 done\(exportHint)；确实无法继续时才输出 fail", to: session)
                        rejected = true
                        blockedDones += 1
                    }
                }
                if rejected, blockedDones >= deps.config.loop.noProgressLimit {
                    record(session: session, step: step, task: task, frame: frame, table: table,
                           lines: ctx.executedLines, results: ctx.results, model: ctx.model,
                           request: ctx.request, timing: makeTiming(ctx), usage: ctx.usage)
                    session.set(status: .failed)
                    let reason = guardRejected
                        ? "done rejected \(blockedDones) times"
                        : "verification rejected done \(blockedDones) times"
                    return TaskResult(outcome: .failed, steps: step + 1, reason: reason)
                }
                if !rejected {
                    let result = ActionResult(actionID: actionID(session, step, ctx.actionIndex),
                                              status: "ok", via: "noop", ms: 0)
                    ctx.results.append(result)
                    record(session: session, step: step, task: task, frame: frame, table: table,
                           lines: ctx.executedLines + [done.line], results: ctx.results,
                           model: ctx.model, request: ctx.request, timing: makeTiming(ctx),
                           usage: ctx.usage)
                    session.set(status: .done)
                    return TaskResult(outcome: .done, steps: step + 1, reason: done.text ?? "")
                }
            }

            let timing = makeTiming(ctx)
            record(session: session, step: step, task: task, frame: frame, table: table,
                   lines: ctx.executedLines, results: ctx.results, model: ctx.model,
                   request: ctx.request, timing: timing, usage: ctx.usage)

            if let fail = ctx.terminalFail {
                session.set(status: .failed)
                return TaskResult(outcome: .failed, steps: step + 1, reason: fail.text ?? "")
            }

            await settle(since: ctx.stepActionTS)

            let focusesTextOnly = ctx.textFocusActions > 0 && ctx.otherScreenActions == 0
            if focusesTextOnly {
                noEffectSteps = 0
                lastNoEffectSignature = ""
                anyNoEffectSteps = 0
                anyNoEffectHinted = false
            } else if ctx.executedAny, ctx.stepTouchesScreen, ctx.stepActionTS >= 0 {
                var hasEffect = deps.source.changed(since: ctx.stepActionTS)
                if ctx.stepScrolls > 0, ctx.stepOtherScreenVerbs == 0, !table.elements.isEmpty {
                    // Dynamic pages (carousels, timers) change pixels without
                    // moving; judge a scroll-only step by element layout instead.
                    let post = deps.source.latest(after: ctx.stepActionTS, waitMs: 50) ?? frame
                    let afterTable = deps.elements.build(frame: post)
                    if !afterTable.elements.isEmpty {
                        hasEffect = viewportSignature(afterTable) != viewportSignature(table)
                    }
                }
                if hasEffect {
                    noEffectSteps = 0
                    lastNoEffectSignature = ""
                    anyNoEffectSteps = 0
                    anyNoEffectHinted = false
                } else if session.history.last?.r == "ok" {
                    // Only a successful action can be judged "no effect"; a failed
                    // one already carries its own reason.
                    session.annotateLastHistory("NO EFFECT: screen did not change")
                    emit("no_effect: screen did not change")
                    if !navigationHinted {
                        navigationHinted = true
                        prepend(navigationHint, to: session)
                        emit("hint: keyboard navigation")
                    }
                    let signature = ctx.executedIntents.joined(separator: "|")
                    if signature == lastNoEffectSignature {
                        noEffectSteps += 1
                    } else {
                        lastNoEffectSignature = signature
                        noEffectSteps = 1
                    }
                    anyNoEffectSteps += 1
                    if noEffectSteps >= deps.config.loop.noProgressLimit {
                        emit("no_progress: same actions had no effect \(noEffectSteps)x")
                        session.set(status: .failed)
                        return TaskResult(outcome: .noProgress, steps: step + 1,
                                          reason: "same actions had no effect \(noEffectSteps) times")
                    }
                    if anyNoEffectSteps == deps.config.loop.noProgressLimit * 2, !anyNoEffectHinted {
                        anyNoEffectHinted = true
                        prepend(strategyHint, to: session)
                        emit("hint: switch strategy")
                    }
                }
            }

            let limit = deps.config.loop.noProgressLimit
            if ctx.sawMeaningfulAction {
                silentSteps = 0
                neutralSteps = 0
            } else if ctx.sawNeutralAction {
                neutralSteps += 1
            } else {
                silentSteps += 1
            }
            if silentSteps >= limit {
                emit("no_progress: model returned no actions")
                session.set(status: .failed)
                return TaskResult(outcome: .noProgress, steps: step + 1, reason: "model returned no actions")
            }
            if !ctx.sawMeaningfulAction, !ctx.sawNeutralAction, step + 1 < deps.config.loop.maxSteps {
                prepend("上一步只输出了说明（say）或没有有效动作，界面没有变化。下一步必须直接输出一个界面动作（如 click #N、type \"内容\"、press enter），不要只输出 say 或计划。",
                        to: session)
                emit("hint: interface action required")
            }
            if neutralSteps == limit {
                prepend("已重复 \(neutralSteps) 次只执行不改变画面的动作（wait / point / move / focus）且界面没有进展：禁止原样重发，下一步必须执行界面操作动作（如 click #N、type \"内容\"、press enter）。",
                        to: session)
                emit("repeat note: \(neutralSteps)x neutral action")
            }
            if neutralSteps >= limit * 2 {
                emit("no_progress: repeated actions")
                session.set(status: .failed)
                return TaskResult(outcome: .noProgress, steps: step + 1, reason: "repeated actions")
            }

            // Repeats are judged on the intent, not the literal line: element
            // numbers and coordinates are renumbered every frame, so the same
            // attempt at "type into the Name field" would otherwise look new
            // on every step and the guard would never fire. Screen-neutral
            // actions (wait/say/point/move/focus) are left out of the
            // signature so they cannot break a repeated intent streak or
            // count as progress.
            let intents = ctx.attemptedIntents
            let signature = intents.joined(separator: "|")
            if !signature.isEmpty {
                if signature == repeats.lastSignature {
                    repeats.sameCount += 1
                    repeats.lastIntents = intents
                } else {
                    if !repeats.lastSignature.isEmpty, signature == repeats.prevSignature {
                        repeats.cycleCount += 1
                    } else {
                        repeats.cycleCount = 0
                    }
                    repeats.prevSignature = repeats.lastSignature
                    repeats.prevIntents = repeats.lastIntents
                    repeats.sameCount = 1
                    repeats.lastSignature = signature
                    repeats.lastIntents = intents
                    if repeats.cycleCount == 0 { strategyEscapeOffered = false }
                }
                if repeats.sameCount == limit {
                    let hint = "同一组动作已连续 \(repeats.sameCount) 次重复且界面没有进展：禁止原样重发，必须改变做法、改变坐标或先用 press z 撤销后重试；导航可用键盘，cmd+↑ 回上一层，cmd+shift+g 前往文件夹。"
                    prepend(hint, to: session)
                    emit("repeat note: \(repeats.sameCount)x \(signature)")
                }
                if repeats.cycleCount == limit {
                    prepend("动作在两个操作之间交替重复且界面没有进展：停止反复点击或检查已完成的界面。若任务要求的操作已经完成，下一步直接执行保存或导出（例如 open \"终端\" 运行导出命令）或输出 done；否则换一种完全不同的做法。禁止原样重发。",
                            to: session)
                    emit("hint: alternating actions")
                }
                if repeats.sameCount >= limit * 2 {
                    if strategyEscapeOffered || step + 1 >= deps.config.loop.maxSteps {
                        emit("no_progress: repeated actions")
                        session.set(status: .failed)
                        return TaskResult(outcome: .noProgress, steps: step + 1, reason: "repeated actions")
                    }
                    strategyEscapeOffered = true
                    prepend(strategyHint, to: session)
                    emit("hint: switch strategy")
                } else if repeats.cycleCount >= limit * 2 {
                    if strategyEscapeOffered || step + 1 >= deps.config.loop.maxSteps {
                        emit("no_progress: alternating repeated actions")
                        session.set(status: .failed)
                        return TaskResult(outcome: .noProgress, steps: step + 1, reason: "alternating repeated actions")
                    }
                    strategyEscapeOffered = true
                    prepend(strategyHint, to: session)
                    emit("hint: switch strategy")
                }
            }

            if !navigationHinted, step + 1 >= max(2, deps.config.loop.maxSteps / 2) {
                navigationHinted = true
                prepend(navigationHint, to: session)
                emit("hint: keyboard navigation")
            }
        }

        session.set(status: .failed)
        return TaskResult(outcome: .exhausted, steps: deps.config.loop.maxSteps, reason: "step budget exhausted")
    }

    public func stop() {
        deps.transport.cancel()
        deps.runner.releaseHeld()
        deps.source.stop()
    }

    private func handleLine(_ line: String, context ctx: StepContext) async -> ProcessOutcome {
        if ctx.stopActions { return .stopStream }
        let parsed = LineParser.parse(line)
        guard case .success(let action) = parsed else {
            var detail = "unparsable"
            if case .failure(let e) = parsed { detail = e.description }
            emit("parse_error: \(line)")
            ctx.session.append(history: HistoryItem(a: line, r: "parse_error: \(detail)"))
            return .proceed
        }
        ctx.sawValidLine = true
        if action.verb == .done || action.verb == .fail || action.changesScreen {
            ctx.sawMeaningfulAction = true
        } else if action.verb != .say {
            ctx.sawNeutralAction = true
        }
        if let n = action.elementNumber, ctx.table.resolve(n) == nil {
            emit("stale_target: #\(n)")
            ctx.session.append(history: HistoryItem(a: action.line, r: "FAILED: stale_target"))
            prepend("元素 #\(n) 不在当前元素表中：只能使用 [elements] 里列出的编号，或改用 click x y 按截图坐标点击。",
                    to: ctx.session)
            ctx.stopActions = true
            return .stopStream
        }
        if case .failure(let why) = LineParser.validate(
            action, caps: deps.caps, imageWidth: ctx.frame.width, imageHeight: ctx.frame.height)
        {
            emit("invalid: \(why)")
            ctx.session.append(history: HistoryItem(a: action.line, r: "FAILED: \(why)"))
            return .proceed
        }
        if !ctx.session.isCurrent(ctx.token) || ctx.session.status == .stopping {
            deps.transport.cancel()
            return .finish(TaskResult(outcome: .stopped, steps: ctx.step, reason: "stopped"))
        }
        let intent = guardIntent(action, table: ctx.table) ?? ""
        if !intent.isEmpty {
            let limit = deps.config.loop.noProgressLimit
            let slot = ctx.attemptedIntents.count
            let repeatingSame = repeats.sameCount >= limit
                && slot < repeats.lastIntents.count && repeats.lastIntents[slot] == intent
            let repeatingCycle = repeats.cycleCount >= limit
                && slot < repeats.prevIntents.count && repeats.prevIntents[slot] == intent
            if repeatingSame || repeatingCycle {
                ctx.attemptedIntents.append(intent)
                let count = repeatingSame ? repeats.sameCount + 1 : repeats.cycleCount + 1
                let detail = repeatingSame
                    ? "duplicate action repeated \(count)x"
                    : "duplicate action alternating between two steps (\(count)x)"
                ctx.session.append(history: HistoryItem(a: historyAction(action, table: ctx.table),
                                                        r: "BLOCKED: \(detail)"))
                prepend("重复动作已被拒绝执行：禁止原样重发，下一步必须换动作、换坐标或先撤销。",
                        to: ctx.session)
                emit("blocked: \(detail) \(intent)")
                ctx.stopActions = true
                return .stopStream
            }
        }
        let gate = makeGate(table: ctx.table, frame: ctx.frame, executed: ctx.actionIndex)
        switch SafetyGate.check(action, gate) {
        case .deny(let why):
            emit("denied: \(action.line) (\(why))")
            ctx.results.append(ActionResult(actionID: actionID(ctx.session, ctx.step, ctx.actionIndex),
                                            status: "denied", error: why, via: "none", ms: 0))
            ctx.session.append(history: HistoryItem(a: historyAction(action, table: ctx.table),
                                                    r: "DENIED: \(why)"))
            return .proceed
        case .confirm(let prompt):
            ctx.session.set(status: .waitingConfirm)
            let ok = await deps.confirmer.confirm(prompt)
            if !ctx.session.isCurrent(ctx.token) || ctx.session.status == .stopping {
                deps.transport.cancel()
                return .finish(TaskResult(outcome: .stopped, steps: ctx.step, reason: "stopped"))
            }
            ctx.session.set(status: .running)
            if !ok {
                emit("declined: \(action.line)")
                ctx.results.append(ActionResult(actionID: actionID(ctx.session, ctx.step, ctx.actionIndex),
                                                status: "denied", error: "declined", via: "none", ms: 0))
                ctx.session.append(history: HistoryItem(a: historyAction(action, table: ctx.table),
                                                        r: "DECLINED"))
                return .proceed
            }
        case .allow:
            break
        }

        if action.verb == .done {
            ctx.pendingDone = action
            ctx.stopActions = true
            return .stopStream
        }

        if ctx.session.status == .paused {
            let alive = await waitWhilePaused(session: ctx.session, token: ctx.token)
            if !alive {
                deps.transport.cancel()
                return .finish(TaskResult(outcome: .stopped, steps: ctx.step, reason: "stopped"))
            }
            emit("resumed: abandoning the rest of step \(ctx.step)")
            ctx.stopActions = true
            return .stopStream
        }

        let refined = await refinedAction(action, context: ctx)
        if !ctx.session.isCurrent(ctx.token) || ctx.session.status == .stopping {
            deps.transport.cancel()
            return .finish(TaskResult(outcome: .stopped, steps: ctx.step, reason: "stopped"))
        }
        let executedAction = compensatedAction(refined, context: ctx)
        let started = deps.clock.now()
        ctx.lastActionFrame = ctx.frame
        let result = await deps.runner.run(executedAction, frame: ctx.frame, table: ctx.table)
        var stamped = result
        stamped.actionID = actionID(ctx.session, ctx.step, ctx.actionIndex)
        stamped.ms = Int(deps.clock.ms(since: started))
        ctx.results.append(stamped)
        ctx.executedAny = true
        if action.changesScreen, ctx.stepActionTS < 0 { ctx.stepActionTS = started }
        let isTextFocus: Bool = {
            guard let n = action.elementNumber, let e = ctx.table.resolve(n) else { return false }
            return ElementRole.focusRoles.contains(e.role)
                && (action.verb == .click || action.verb == .double || action.verb == .focus)
        }()
        if isTextFocus { ctx.textFocusActions += 1 }
        else if action.changesScreen { ctx.otherScreenActions += 1 }
        if action.changesScreen {
            ctx.stepTouchesScreen = true
            if action.verb == .scroll { ctx.stepScrolls += 1 } else { ctx.stepOtherScreenVerbs += 1 }
        }
        ctx.executedLines.append(executedAction.line)
        if !intent.isEmpty {
            ctx.executedIntents.append(intent)
            ctx.attemptedIntents.append(intent)
        }
        ctx.sessionActions.append(executedAction.line)
        ctx.actionIndex += 1
        let now = deps.clock.now()
        ctx.lastActionTS = now
        deps.source.markAction(at: now)

        if action.verb == .click || action.verb == .double || action.verb == .right {
            clicks.append(now)
            clicks.removeAll { now - $0 > 1 }
        }

        if action.verb == .say, let text = action.text {
            ctx.session.set(notes: text)
            emit("note: \(text)")
        }

        let summary = result.error.map { "FAILED: \($0)" } ?? "ok"
        ctx.session.append(history: HistoryItem(a: historyAction(executedAction, table: ctx.table), r: summary))
        emit("act \(executedAction.line) -> \(result.error ?? "ok")")
        if let err = result.error, err.hasPrefix("element_disabled") {
            prepend("该元素当前不可用：换一个元素；导航可用键盘，cmd+↑ 回上一层，cmd+shift+g 前往文件夹。",
                    to: ctx.session)
        }

        if result.error == "stale_target" {
            ctx.stopActions = true
            return .stopStream
        }
        if action.verb == .fail {
            ctx.terminalFail = action
            ctx.stopActions = true
            return .stopStream
        }
        if action.endsStep {
            ctx.stopActions = true
            return .stopStream
        }
        if ctx.actionIndex >= deps.config.loop.maxActionsPerStep {
            ctx.stopActions = true
            return .stopStream
        }
        return .proceed
    }

    /// Before a pixel-addressed action runs, crop and enlarge a window around
    /// its target from the model's frame and ask the model to confirm or
    /// correct the original-frame coordinate. Disabled unless
    /// `loop.coordinate_refinement` is true; element-addressed actions, scroll,
    /// point and semantic verbs are untouched. Single-point actions (`click`,
    /// `double`, `right`, `move`) send one request; `drag` sends one request
    /// each for its start and end points in parallel (intermediate `via`
    /// waypoints are kept as-is), so a drag costs at most one 4 s deadline.
    /// Refinement runs before drift compensation so the shifted action is
    /// already on the model frame coordinates that drift compensation compares
    /// against the fresh frame. Timeouts, request failures and unparsable
    /// replies silently keep the original coordinate of the affected point.
    private func refinedAction(_ action: Action, context ctx: StepContext) async -> Action {
        guard deps.config.loop.coordinateRefinement else { return action }
        if let point = CoordinateRefiner.refinablePoint(action) {
            let outcome = await refinePoint(point, verb: action.verb.rawValue, context: ctx)
            emit(refinementEvent(outcome, original: point, label: nil))
            guard case .refined(let refined) = outcome else { return action }
            var out = action
            out.target = .point(refined)
            return out
        }
        if let endpoints = CoordinateRefiner.refinableDragEndpoints(action) {
            let startPrep = refinementRequest(point: endpoints.start, verb: "drag start", context: ctx)
            let endPrep = refinementRequest(point: endpoints.end, verb: "drag end", context: ctx)
            let startOutcome: PointRefineOutcome
            let endOutcome: PointRefineOutcome
            if let startPrep, let endPrep {
                let transport = deps.transport
                async let s = Loop.refinementOutcome(transport: transport, request: startPrep.request,
                                                     region: startPrep.region)
                async let e = Loop.refinementOutcome(transport: transport, request: endPrep.request,
                                                     region: endPrep.region)
                let pair = await (s, e)
                startOutcome = pair.0
                endOutcome = pair.1
            } else {
                startOutcome = .skipped("decode_failed")
                endOutcome = .skipped("decode_failed")
            }
            emit(refinementEvent(startOutcome, original: endpoints.start, label: "drag start"))
            emit(refinementEvent(endOutcome, original: endpoints.end, label: "drag end"))
            let newStart: Point?
            let newEnd: Point?
            if case .refined(let p) = startOutcome { newStart = p } else { newStart = nil }
            if case .refined(let p) = endOutcome { newEnd = p } else { newEnd = nil }
            return CoordinateRefiner.replacingDragEndpoints(action, start: newStart, end: newEnd) ?? action
        }
        return action
    }

    private func refinementRequest(point: Point, verb: String,
                                   context ctx: StepContext) -> (request: ChatRequest,
                                                                 region: CoordinateRefiner.CropRegion)?
    {
        guard let crop = CoordinateRefiner.crop(
            jpeg: ctx.frame.jpeg, center: point,
            radius: deps.config.loop.coordinateRefinementRadius)
        else { return nil }
        let request = CoordinateRefiner.refineRequest(
            task: ctx.task, point: point, verb: verb,
            cropJPEG: crop.jpeg, region: crop.region)
        return (request, crop.region)
    }

    private func refinePoint(_ point: Point, verb: String,
                             context ctx: StepContext) async -> PointRefineOutcome
    {
        guard let prep = refinementRequest(point: point, verb: verb, context: ctx) else {
            return .skipped("decode_failed")
        }
        return await Loop.refinementOutcome(transport: deps.transport, request: prep.request,
                                            region: prep.region)
    }

    private static func refinementOutcome(transport: ModelTransport, request: ChatRequest,
                                          region: CoordinateRefiner.CropRegion) async -> PointRefineOutcome
    {
        let outcome = await CoordinateRefiner.withTimeout(seconds: CoordinateRefiner.timeoutSeconds) {
            try await transport.complete(request)
        }
        let response: CompletionResult
        switch outcome {
        case .value(let result):
            response = result
        case .timedOut:
            return .skipped("timeout")
        case .failed:
            return .skipped("request_failed")
        }
        guard let refinement = CoordinateRefiner.parse(response.text, region: region) else {
            return .skipped("unparsable")
        }
        switch refinement {
        case .keep:
            return .keep
        case .point(let refined):
            return .refined(refined)
        }
    }

    private func refinementEvent(_ outcome: PointRefineOutcome, original: Point,
                                 label: String?) -> String
    {
        let prefix = label.map { "coordinate_refinement: \($0) " } ?? "coordinate_refinement: "
        switch outcome {
        case .refined(let refined):
            return "\(prefix)\(original.x),\(original.y) -> \(refined.x),\(refined.y)"
        case .keep:
            return "\(prefix)keep \(original.x),\(original.y)"
        case .skipped(let reason):
            return "\(prefix)skip \(reason)"
        }
    }

    /// Before a coordinate action runs, compare the model's frame with the
    /// newest capture and shift the action's screen points by the estimated
    /// whole-screen translation. Disabled unless `loop.drift_compensation` is
    /// true; element-addressed and non-coordinate actions are untouched.
    private func compensatedAction(_ action: Action, context ctx: StepContext) -> Action {
        guard deps.config.loop.driftCompensation,
              DriftCompensator.hasScreenCoordinates(action) else { return action }
        let now = deps.clock.now()
        guard let fresh = deps.source.latest(after: now, waitMs: 0),
              fresh.ts > ctx.frame.ts else {
            emit("drift: skip no_new_frame")
            return action
        }
        let outcome = DriftCompensator.compensate(
            oldJPEG: ctx.frame.jpeg, newJPEG: fresh.jpeg,
            frameWidth: ctx.frame.width, frameHeight: ctx.frame.height,
            newWidth: fresh.width, newHeight: fresh.height,
            maxShiftPx: deps.config.loop.driftCompensationMaxPx)
        switch outcome {
        case .applied(let dx, let dy, _):
            guard let shifted = DriftCompensator.shifted(action, dx: dx, dy: dy,
                                                         width: ctx.frame.width,
                                                         height: ctx.frame.height) else {
                emit("drift: skip below_min")
                return action
            }
            emit("drift: dx=\(dx) dy=\(dy) applied")
            return shifted
        case .skipped(let reason):
            emit("drift: skip \(reason)")
            return action
        }
    }

    private func makeTiming(_ ctx: StepContext) -> StepRecord.Timing {
        let end = ctx.endAt > 0 ? ctx.endAt : deps.clock.now()
        let upload = ctx.firstEventAt.map { max(0, Int(($0 - ctx.stepStart) * 1000)) } ?? 0
        let ttft = ctx.firstContentAt.map { max(0, Int(($0 - ctx.stepStart) * 1000)) } ?? 0
        let firstContent = ctx.firstContentAt ?? end
        let decode = max(0, Int((end - firstContent) * 1000))
        return StepRecord.Timing(captureMS: 0, uploadMS: upload, ttftMS: ttft,
                                 decodeMS: decode, settleMS: 0)
    }

    private func waitWhilePaused(session: SessionState, token: UUID) async -> Bool {
        while session.status == .paused {
            if !session.isCurrent(token) { return false }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return true
    }

    private func settle(since actionTS: Double) async {
        let now = deps.clock.now()
        let start = actionTS >= 0 ? actionTS : now
        let quiet = Double(deps.config.capture.settleQuietMS) / 1000
        let deadline = now + Double(deps.config.capture.settleMaxMS) / 1000
        while deps.clock.now() < deadline {
            if deps.clock.now() - start >= quiet,
               deps.source.quietFor(ms: deps.config.capture.settleQuietMS) { return }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
    }

    /// Coarse viewport identity: role, label, value and rounded center of every
    /// element. Ignores dynamic pixels that do not move or replace controls.
    private func viewportSignature(_ table: ElementTable) -> String {
        table.elements.map { e in
            let x = Int((e.center.first ?? 0).rounded())
            let y = Int((e.center.dropFirst().first ?? 0).rounded())
            return "\(e.role)|\(e.label)|\(e.value)|\(x),\(y)"
        }.joined(separator: "\n")
    }

    /// Screen-neutral actions are left out of repeat tracking so a wait,
    /// point or move inserted between attempts cannot reset a repeated streak.
    private func guardIntent(_ action: Action, table: ElementTable) -> String? {
        switch action.verb {
        case .done, .fail:
            return nil
        default:
            break
        }
        guard action.changesScreen else { return nil }
        let signature = intentSignature(action, table: table)
        return signature.isEmpty ? nil : signature
    }

    /// Coarse identity of an attempt: verb, the element's role and label, keys
    /// and text. Element numbers are left out on purpose; pixel coordinates are
    /// kept for coordinate-addressed actions, since drawing several strokes at
    /// different points is a different attempt even though the verb repeats.
    /// Scroll identity is its dy, so different targets with the same direction
    /// still count as one repeated attempt.
    private func intentSignature(_ action: Action, table: ElementTable) -> String {
        if action.verb == .scroll {
            return "scroll dy=\(action.dy ?? 0)"
        }
        var parts = [action.verb.rawValue]
        if let n = action.elementNumber, let e = table.resolve(n) {
            let name = e.label.isEmpty ? String(e.value.prefix(40)) : e.label
            parts.append("\(e.role)|\(name)")
        } else if case .point(let p)? = action.target {
            let pts = [p] + action.via + (action.to.map { [$0] } ?? [])
            parts.append(pts.map { "\($0.x),\($0.y)" }.joined(separator: "->"))
        }
        if let keys = action.keys, !keys.isEmpty {
            parts.append(action.verb == .press
                         ? canonicalChord(keys).joined(separator: "+")
                         : keys.joined(separator: "+"))
        }
        if let text = action.text, !text.isEmpty {
            parts.append(String(text.prefix(40)))
        }
        return parts.joined(separator: " ")
    }

    /// Normalizes a press chord so equivalent spellings (`command` / `cmd`,
    /// modifier order, `return` / `enter`) share one repeat-guard key.
    private func canonicalChord(_ keys: [String]) -> [String] {
        let order = ["cmd": 0, "ctrl": 1, "alt": 2, "shift": 3]
        var modifiers: [String] = []
        var rest: [String] = []
        for raw in keys {
            var key = raw.lowercased()
            switch key {
            case "command": key = "cmd"
            case "control": key = "ctrl"
            case "option": key = "alt"
            case "return": key = "enter"
            case "escape": key = "esc"
            case "backspace": key = "delete"
            default: break
            }
            if order[key] != nil {
                if !modifiers.contains(key) { modifiers.append(key) }
            } else {
                rest.append(key)
            }
        }
        modifiers.sort { (order[$0] ?? 0) < (order[$1] ?? 0) }
        return modifiers + rest
    }

    /// Puts a hint in front of the notes so it survives the 800-char cap and
    /// stays visible even when the model sent its own note.
    private func prepend(_ hint: String, to session: SessionState) {
        let base = session.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        session.set(notes: base.isEmpty ? hint : hint + "；" + base)
    }

    private func makeGate(table: ElementTable, frame: Frame, executed: Int) -> GateContext {
        GateContext(
            caps: deps.caps,
            imageWidth: frame.width,
            imageHeight: frame.height,
            actionsThisStep: executed,
            maxActionsPerStep: deps.config.loop.maxActionsPerStep,
            secureNumbers: table.secureNumbers,
            knownApps: deps.knownApps,
            clicksLastSecond: clicks.count,
            maxClicksPerSecond: deps.config.gate.maxClicksPerSec,
            confirmOverrides: deps.config.gate.confirm
        )
    }

    /// Canonical line plus the element it resolved to, so the next prompt can
    /// tell a click on "保存" from a click on a bare coordinate.
    private func historyAction(_ action: Action, table: ElementTable) -> String {
        guard let n = action.elementNumber, let e = table.resolve(n) else { return action.line }
        var tag = e.role
        if !e.label.isEmpty {
            tag += " \"\(e.label.replacingOccurrences(of: "\"", with: "\\\""))\""
        }
        tag += " @\(Int(e.center[0].rounded())),\(Int(e.center[1].rounded()))"
        return "\(action.line) [\(tag)]"
    }

    private func actionID(_ session: SessionState, _ step: Int, _ index: Int) -> String {
        let digest = FrameHash.of(Data("\(session.id):\(step):\(index)".utf8))
        return String(digest.prefix(12))
    }

    private func record(session: SessionState, step: Int, task: String, frame: Frame, table: ElementTable,
                        lines: [String], results: [ActionResult], model: String, request: ChatRequest,
                        timing: StepRecord.Timing, usage: ChatUsage?)
    {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let digest = (try? encoder.encode(request)).map { FrameHash.of($0) } ?? ""
        let record = StepRecord(
            ts: Int(deps.clock.now() * 1000),
            session: session.id,
            step: step,
            task: task,
            frame: StepRecord.FrameRef(id: frame.id, seq: frame.seq, ts: Int(frame.ts * 1000), hash: frame.hash),
            table: StepRecord.TableRef(id: table.id, n: table.elements.count),
            promptDigest: digest,
            model: model,
            raw: lines.joined(separator: "\n"),
            actions: lines,
            results: results,
            timing: timing,
            usage: usage
        )
        deps.recorder.append(record)
        deps.recorder.save(frame: frame, elements: table.wireLines)
    }

    private func emit(_ line: String) {
        onEvent?(line)
    }
}
