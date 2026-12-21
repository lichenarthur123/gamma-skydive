import AppKit
import CoreGraphics
import Foundation
import GammaSkydiveCore
import GammaSkydivePlatform
import GammaSkydiveTransport

final class ShellConfirmer: Confirmer, @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    var onPrompt: ((String) -> Void)?
    var autoAllowAll = false
    var onAutoAllow: ((String) -> Void)?

    var hasPending: Bool {
        lock.lock()
        defer { lock.unlock() }
        return continuation != nil
    }

    func confirm(_ prompt: String) async -> Bool {
        if autoAllowAll {
            onAutoAllow?(prompt)
            return true
        }
        return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
            lock.lock()
            continuation = cont
            lock.unlock()
            onPrompt?(prompt)
        }
    }

    func resolve(_ allow: Bool) {
        lock.lock()
        let current = continuation
        continuation = nil
        lock.unlock()
        current?.resume(returning: allow)
    }

    func cancelPending() {
        resolve(false)
    }
}

final class RunContext {
    let task: String
    let mode: String
    let config: Config
    let clock: SessionClock
    let session: SessionState
    let capturer: ScreenCapturer
    let elements: AXElementSource
    let runner: MacActionRunner
    let client: ModelClient
    let confirmer: ShellConfirmer
    let loop: Loop
    let tap: UserInputTap
    let maxSteps: Int
    let started: Date

    init(task: String, mode: String, config: Config, clock: SessionClock, session: SessionState,
         capturer: ScreenCapturer, elements: AXElementSource, runner: MacActionRunner,
         client: ModelClient, confirmer: ShellConfirmer, loop: Loop, tap: UserInputTap,
         maxSteps: Int, started: Date)
    {
        self.task = task
        self.mode = mode
        self.config = config
        self.clock = clock
        self.session = session
        self.capturer = capturer
        self.elements = elements
        self.runner = runner
        self.client = client
        self.confirmer = confirmer
        self.loop = loop
        self.tap = tap
        self.maxSteps = maxSteps
        self.started = started
    }
}

final class ShellController: NSObject, NSWindowDelegate {
    private struct DoneInfo {
        let task: String
        let title: String
        let color: NSColor
        let steps: Int
        let maxSteps: Int
        let showSteps: Bool
        let reason: String
        let elapsed: TimeInterval
    }

    private enum State {
        case idle
        case running(RunContext)
        case done(DoneInfo)
    }

    private let config: Config
    private let configPath: String?
    private let fullAccess: Bool
    private let ownPID = ProcessInfo.processInfo.processIdentifier
    private let panel: FloatingPanel
    private let content: PanelContentView
    private var hotKeys: HotKeyCenter?
    private var timer: Timer?
    private var activationObserver: NSObjectProtocol?
    private let defaultsXKey = "gamma.skydive.shell.x"
    private let defaultsTopKey = "gamma.skydive.shell.top"

    private var state: State = .idle
    private var pendingConfirm: String?
    private var selectedMode: String
    private var lastExternalApp: NSRunningApplication?
    private var isPanelVisible = false
    private var actionCounter = 0

    private let activeFooter = "Esc 暂停 · Esc×2 急停 · ⌥. 暂停/恢复 · ⌥Space 收起"

    init(config: Config, configPath: String?, mode: String, fullAccess: Bool) {
        self.config = config
        self.configPath = configPath
        self.fullAccess = fullAccess
        self.selectedMode = mode
        let initialRect = NSRect(x: 0, y: 0, width: PanelMetrics.width, height: PanelMetrics.idleMinHeight)
        self.panel = FloatingPanel(contentRect: initialRect,
                                   styleMask: [.borderless, .nonactivatingPanel],
                                   backing: .buffered,
                                   defer: false)
        self.content = PanelContentView(frame: NSRect(origin: .zero, size: initialRect.size))
        if let front = NSWorkspace.shared.frontmostApplication,
           front.processIdentifier != ProcessInfo.processInfo.processIdentifier
        {
            lastExternalApp = front
        }
        super.init()
        configurePanel()
        configureCallbacks()
        configureMenu()
    }

    deinit {
        if let activationObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(activationObserver)
        }
        timer?.invalidate()
    }

    private func configurePanel() {
        panel.delegate = self
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.sharingType = .none
        panel.isMovableByWindowBackground = false
        panel.animationBehavior = .none
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.ignoresMouseEvents = false
        content.autoresizingMask = [.width, .height]
        panel.contentView = content
    }

    private func configureCallbacks() {
        content.onSubmit = { [weak self] task in self?.submit(task: task) }
        content.onModeToggle = { [weak self] in self?.toggleMode() }
        content.onConfirm = { [weak self] allow in self?.resolveConfirm(allow: allow) }
        content.onNewTask = { [weak self] in self?.beginNewTask() }
        content.onCancel = { [weak self] in self?.handleInputCancel() }
        content.onTextChanged = { [weak self] in self?.inputTextChanged() }
    }

    private func configureMenu() {
        let menu = NSMenu()
        let reset = NSMenuItem(title: "重置面板位置", action: #selector(resetPositionAction), keyEquivalent: "")
        reset.target = self
        menu.addItem(reset)
        menu.addItem(NSMenuItem.separator())
        let quit = NSMenuItem(title: "退出 Gamma Skydive", action: #selector(quitAction), keyEquivalent: "")
        quit.target = self
        menu.addItem(quit)
        content.menu = menu
    }

    func start() {
        content.fullAccess = fullAccess
        content.setMode(selectedMode)
        configureHotKeys()
        observeActivations()
        let timer = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            self?.refreshStatus()
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
        positionPanelInitial()
        showPanel(focusInput: true)
        updateBorder()
        log("gamma-skydive-shell ready config \(configPath ?? Config.defaultPath) mode \(selectedMode) fullAccess \(fullAccess)")
        log("hotkeys: ⌥Space 呼出/收起 · ⌥. 暂停/恢复 · Esc 暂停(满1s后恢复) · Esc×2 急停")
    }

    private func configureHotKeys() {
        let center = HotKeyCenter()
        center.register(keyCode: ShellKeys.space, modifiers: ShellKeys.option) { [weak self] in
            self?.togglePanel()
        }
        center.register(keyCode: ShellKeys.period, modifiers: ShellKeys.option) { [weak self] in
            self?.pauseHotKey()
        }
        hotKeys = center
    }

    private func observeActivations() {
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                  app.processIdentifier != self.ownPID
            else { return }
            self.lastExternalApp = app
        }
    }

    // MARK: - Position and visibility

    private func positionPanelInitial() {
        let width = PanelMetrics.width
        let defaults = UserDefaults.standard
        let frame: NSRect
        if defaults.object(forKey: defaultsXKey) != nil,
           defaults.object(forKey: defaultsTopKey) != nil
        {
            let x = CGFloat(defaults.double(forKey: defaultsXKey))
            let top = CGFloat(defaults.double(forKey: defaultsTopKey))
            frame = NSRect(x: x, y: top - PanelMetrics.idleMinHeight,
                           width: width, height: PanelMetrics.idleMinHeight)
        } else {
            let screen = NSScreen.main ?? NSScreen.screens.first
            let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
            frame = NSRect(x: vf.midX - width / 2,
                           y: vf.maxY - 16 - PanelMetrics.idleMinHeight,
                           width: width, height: PanelMetrics.idleMinHeight)
        }
        panel.setFrame(frame, display: false)
        resizePanel(to: content.desiredIdleHeight())
    }

    private func resizePanel(to height: CGFloat) {
        let width = PanelMetrics.width
        let current = panel.frame
        let probe = NSPoint(x: current.midX, y: current.maxY - 1)
        let screen = NSScreen.screens.first { $0.frame.contains(probe) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        var x = current.origin.x
        var top = current.maxY
        x = min(max(x, vf.minX + 8), vf.maxX - width - 8)
        if top > vf.maxY - 8 { top = vf.maxY - 8 }
        if top - height < vf.minY + 8 { top = vf.minY + 8 + height }
        let frame = NSRect(x: x, y: top - height, width: width, height: height)
        panel.setFrame(frame, display: true)
        content.frame = NSRect(origin: .zero, size: frame.size)
        content.needsLayout = true
        content.layoutSubtreeIfNeeded()
        content.updateTimelineLayout()
        savePosition()
    }

    private func savePosition() {
        let frame = panel.frame
        let defaults = UserDefaults.standard
        defaults.set(Double(frame.origin.x), forKey: defaultsXKey)
        defaults.set(Double(frame.maxY), forKey: defaultsTopKey)
    }

    func windowDidMove(_ notification: Notification) {
        savePosition()
    }

    private func showPanel(focusInput: Bool) {
        panel.orderFrontRegardless()
        isPanelVisible = true
        if focusInput, case .idle = state {
            panel.makeKey()
            content.focusInput()
        }
    }

    private func hidePanel() {
        if panel.isKeyWindow {
            panel.resignKey()
            restoreFrontmostApp()
        }
        panel.orderOut(nil)
        isPanelVisible = false
    }

    private func restoreFrontmostApp() {
        guard let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier == ownPID
        else { return }
        guard let target = lastExternalApp else { return }
        if #available(macOS 14.0, *) {
            target.activate()
        } else {
            target.activate(options: [])
        }
    }

    private func togglePanel() {
        switch state {
        case .idle:
            if isPanelVisible && panel.isKeyWindow {
                hidePanel()
            } else {
                showPanel(focusInput: true)
            }
        case .running:
            if isPanelVisible {
                hidePanel()
            } else {
                showPanel(focusInput: false)
            }
        case .done:
            beginNewTask()
        }
    }

    private func beginNewTask() {
        guard case .done = state else { return }
        state = .idle
        pendingConfirm = nil
        actionCounter = 0
        content.clearInput()
        content.clearTimeline()
        content.setTask("")
        content.setAppLine("")
        content.setFooter("")
        content.setPhase(.idle)
        updateBorder()
        resizePanel(to: content.desiredIdleHeight())
        showPanel(focusInput: true)
    }

    private func handleInputCancel() {
        guard case .idle = state else { return }
        hidePanel()
    }

    private func inputTextChanged() {
        guard case .idle = state else { return }
        let height = content.desiredIdleHeight()
        if abs(panel.frame.height - height) > 0.5 {
            resizePanel(to: height)
        }
    }

    private func toggleMode() {
        guard case .idle = state else { return }
        selectedMode = selectedMode == "drive" ? "dry_run" : "drive"
        content.setMode(selectedMode)
        updateBorder()
        log("mode \(selectedMode)")
    }

    private func updateBorder() {
        switch state {
        case .idle:
            content.setBorder(selectedMode == "drive" ? NSColor.systemOrange.withAlphaComponent(0.85) : nil)
        case .running(let ctx):
            if pendingConfirm != nil {
                content.setBorder(NSColor.systemYellow.withAlphaComponent(0.85))
            } else if ctx.session.status == .paused {
                content.setBorder(NSColor.systemYellow.withAlphaComponent(0.55))
            } else {
                content.setBorder(nil)
            }
        case .done(let info):
            content.setBorder(info.color.withAlphaComponent(0.55))
        }
    }

    // MARK: - Task lifecycle

    private func submit(task: String) {
        guard case .idle = state else { return }
        let mode = selectedMode
        var cfg = config
        cfg.input.mode = mode

        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID {
            lastExternalApp = front
        }
        let targetName = lastExternalApp?.localizedName ?? "-"

        let clock = SessionClock()
        let session = SessionState(id: SessionState.newID(), task: task)
        let capturer = ScreenCapturer(config: cfg, clock: clock)
        let panelNumber = panel.windowNumber
        capturer.excludedWindowIDs = {
            panelNumber > 0 ? [CGWindowID(panelNumber)] : []
        }
        let elements = AXElementSource(options: cfg.ax)
        let runner = MacActionRunner(config: cfg, clock: clock, ax: elements,
                                     mode: mode == "drive" ? .drive : .dryRun)
        let token = ProcessInfo.processInfo.environment["GAMMA_SKYDIVE_TOKEN"]
        let client: ModelClient
        let recorder: JSONLRecorder
        do {
            client = try ModelClient(baseURL: cfg.transport.baseURL, token: token, config: cfg.transport)
            recorder = try JSONLRecorder(root: cfg.log.dir, session: session.id)
        } catch {
            content.clearInput()
            let elapsed = 0.0
            enterDone(DoneInfo(task: task, title: "无法开始", color: .systemRed, steps: 0,
                               maxSteps: cfg.loop.maxSteps, showSteps: false,
                               reason: "初始化失败：\(error)", elapsed: elapsed))
            return
        }

        let confirmer = ShellConfirmer()
        confirmer.autoAllowAll = fullAccess
        confirmer.onPrompt = { [weak self] prompt in
            DispatchQueue.main.async { self?.presentConfirm(prompt) }
        }
        if fullAccess {
            confirmer.onAutoAllow = { [weak self] prompt in
                log("confirm auto-allowed: \(prompt)")
                DispatchQueue.main.async { [weak self] in
                    self?.appendSystemLine("全权模式自动允许：\(prompt)", color: .systemYellow)
                }
            }
        }
        let loop = Loop(deps: .init(config: cfg, clock: clock, source: capturer, elements: elements,
                                    transport: client, runner: runner, confirmer: confirmer,
                                    recorder: recorder, caps: Set(Verb.allCases),
                                    knownApps: Apps.known))
        loop.onEvent = { [weak self] line in
            self?.handleLoopEvent(line)
        }

        let tap = UserInputTap(clock: clock, tolerance: cfg.gate.pointerTolerance)
        tap.agentBusy = { session.status == .running }
        tap.shouldIgnore = { [weak self] input in
            self?.shouldIgnoreTapInput(input) ?? false
        }
        tap.onInterrupt = { [weak self] in
            session.pause(.userInput, at: clock.now())
            log("paused: user input")
            self?.refreshStatus()
        }
        tap.onKill = { [weak self] in
            session.stop()
            confirmer.cancelPending()
            loop.stop()
            log("stopped: kill switch")
            DispatchQueue.main.async { self?.handleKillState() }
        }
        tap.onEscape = { [weak self] in
            if session.status == .paused {
                if session.canResume(now: clock.now(), hold: 1.0) {
                    session.resume()
                    log("resumed: press esc twice to stop")
                } else {
                    log("esc: paused, wait 1 s then press esc again to resume")
                }
            } else if session.status == .running {
                log("esc: pause; press again within 1 s to stop")
            }
            self?.refreshStatus()
        }

        let ctx = RunContext(task: task, mode: mode, config: cfg, clock: clock, session: session,
                             capturer: capturer, elements: elements, runner: runner, client: client,
                             confirmer: confirmer, loop: loop, tap: tap, maxSteps: cfg.loop.maxSteps,
                             started: Date())
        let tapStarted = tap.start()
        if !tapStarted {
            log("input tap unavailable: \(tap.error ?? "unknown")")
        }

        pendingConfirm = nil
        actionCounter = 0
        state = .running(ctx)
        content.clearInput()
        content.clearTimeline()
        content.setTask(task)
        content.setAppLine("")
        content.setFooter(activeFooter)
        content.setStatus(text: "准备中", color: .systemGray, step: "step 1/\(ctx.maxSteps)",
                          time: "0.0s", showNewTask: false)
        content.setPhase(.active)
        updateBorder()
        panel.ignoresMouseEvents = true
        panel.resignKey()
        restoreFrontmostApp()
        resizePanel(to: PanelMetrics.activeHeight)
        appendSystemLine("session \(session.id) · \(mode)\(fullAccess ? " · 全权模式" : "")",
                         color: .secondaryLabelColor)
        if !tapStarted {
            appendSystemLine("输入监听不可用，Esc 急停不可用", color: .systemOrange)
        }
        refreshStatus()
        log("session \(session.id) mode \(mode)\(fullAccess ? " full-access" : "") task \(task)")
        log("target app \(targetName)")

        Task.detached(priority: .userInitiated) { [weak self] in
            await self?.execute(ctx)
        }
    }

    private func execute(_ ctx: RunContext) async {
        do {
            try await ctx.capturer.start()
        } catch {
            ctx.tap.stop()
            ctx.client.cancel()
            ctx.runner.releaseHeld()
            ui { [weak self] in
                self?.failRun(ctx, message: "采集失败：\(error)。请检查屏幕录制权限")
            }
            return
        }
        let result = await ctx.loop.run(task: ctx.task, session: ctx.session)
        ctx.tap.stop()
        ctx.capturer.stop()
        ctx.runner.releaseHeld()
        ctx.client.cancel()
        ctx.confirmer.cancelPending()
        ui { [weak self] in
            self?.finishRun(ctx, result: result)
        }
    }

    private func finishRun(_ ctx: RunContext, result: Loop.TaskResult) {
        guard case .running(let current) = state, current === ctx else { return }
        let elapsed = Date().timeIntervalSince(ctx.started)
        let info = DoneInfo(task: ctx.task, title: title(for: result.outcome),
                            color: color(for: result.outcome), steps: result.steps,
                            maxSteps: ctx.maxSteps, showSteps: true,
                            reason: result.reason, elapsed: elapsed)
        enterDone(info)
        log("outcome \(result.outcome.rawValue) steps \(result.steps) reason \(result.reason)")
    }

    private func failRun(_ ctx: RunContext, message: String) {
        guard case .running(let current) = state, current === ctx else { return }
        let elapsed = Date().timeIntervalSince(ctx.started)
        let info = DoneInfo(task: ctx.task, title: "无法开始", color: .systemRed, steps: 0,
                            maxSteps: ctx.maxSteps, showSteps: false, reason: message,
                            elapsed: elapsed)
        enterDone(info)
        log("capture failed: \(message)")
    }

    private func enterDone(_ info: DoneInfo) {
        state = .done(info)
        pendingConfirm = nil
        content.setPhase(.finished)
        content.setTask(info.task)
        content.setAppLine("")
        content.setFooter(footer(for: info))
        updateBorder()
        panel.ignoresMouseEvents = false
        panel.resignKey()
        restoreFrontmostApp()
        resizePanel(to: PanelMetrics.activeHeight)
        refreshStatus()
        if !isPanelVisible {
            showPanel(focusInput: false)
        }
    }

    private func title(for outcome: Loop.Outcome) -> String {
        switch outcome {
        case .done: return "已完成"
        case .failed: return "失败"
        case .stopped: return "已停止"
        case .noProgress: return "无进展"
        case .exhausted: return "步数用尽"
        }
    }

    private func color(for outcome: Loop.Outcome) -> NSColor {
        switch outcome {
        case .done: return .systemGreen
        case .failed: return .systemRed
        case .stopped: return .systemGray
        case .noProgress: return .systemOrange
        case .exhausted: return .systemOrange
        }
    }

    private func footer(for info: DoneInfo) -> String {
        let reason = info.reason.trimmingCharacters(in: .whitespacesAndNewlines)
        return reason.isEmpty ? "⌥Space 新任务" : "\(reason) · ⌥Space 新任务"
    }

    private func presentConfirm(_ prompt: String) {
        guard case .running(let ctx) = state, ctx.confirmer.hasPending else { return }
        pendingConfirm = prompt
        content.setConfirm(prompt: prompt)
        content.setPhase(.confirm)
        content.setFooter("需要你的确认 · Esc×2 急停")
        updateBorder()
        panel.ignoresMouseEvents = false
        if !isPanelVisible {
            showPanel(focusInput: false)
        }
        resizePanel(to: PanelMetrics.activeHeight)
        panel.makeKey()
        content.needsLayout = true
        content.layoutSubtreeIfNeeded()
        refreshStatus()
        log("confirm: \(prompt)")
    }

    private func resolveConfirm(allow: Bool) {
        guard case .running(let ctx) = state, let prompt = pendingConfirm else { return }
        pendingConfirm = nil
        content.setPhase(.active)
        content.setFooter(activeFooter)
        updateBorder()
        panel.ignoresMouseEvents = true
        panel.resignKey()
        restoreFrontmostApp()
        resizePanel(to: PanelMetrics.activeHeight)
        appendSystemLine(allow ? "已允许：\(prompt)" : "已拒绝：\(prompt)",
                         color: allow ? .systemGreen : .secondaryLabelColor)
        ctx.confirmer.resolve(allow)
        refreshStatus()
        log("confirm \(allow ? "allowed" : "declined"): \(prompt)")
    }

    private func handleKillState() {
        if pendingConfirm != nil {
            pendingConfirm = nil
            content.setPhase(.active)
            content.setFooter(activeFooter)
            panel.ignoresMouseEvents = true
            panel.resignKey()
            restoreFrontmostApp()
            resizePanel(to: PanelMetrics.activeHeight)
        }
        updateBorder()
        refreshStatus()
    }

    // MARK: - Hotkeys and tap filtering

    private func pauseHotKey() {
        guard case .running(let ctx) = state, pendingConfirm == nil else { return }
        switch ctx.session.status {
        case .running:
            ctx.session.pause(.manual, at: ctx.clock.now())
            log("paused: hotkey")
        case .paused:
            if ctx.session.canResume(now: ctx.clock.now(), hold: 1.0) {
                ctx.session.resume()
                log("resumed: hotkey")
            } else {
                log("pause key: paused, wait 1 s then press again to resume")
            }
        default:
            break
        }
        refreshStatus()
    }

    private func shouldIgnoreTapInput(_ input: ObservedInput) -> Bool {
        if isControlHotkey(input) { return true }
        guard panel.isKeyWindow else { return false }
        if case .running = state, input.kind == .keyDown, input.keyCode == 53 {
            return false
        }
        return true
    }

    private func isControlHotkey(_ input: ObservedInput) -> Bool {
        guard input.kind == .keyDown, let code = input.keyCode else { return false }
        guard code == 49 || code == 47 else { return false }
        let mods = CGEventFlags(rawValue: input.modifiers)
        guard mods.contains(.maskAlternate) else { return false }
        let others: CGEventFlags = [.maskCommand, .maskControl, .maskShift]
        return mods.intersection(others).isEmpty
    }

    // MARK: - Status refresh

    private func refreshStatus() {
        if !Thread.isMainThread {
            DispatchQueue.main.async { [weak self] in self?.refreshStatus() }
            return
        }
        switch state {
        case .idle:
            return
        case .running(let ctx):
            let status = ctx.session.status
            let elapsed = String(format: "%.1fs", Date().timeIntervalSince(ctx.started))
            let step = "step \(min(ctx.session.step + 1, ctx.maxSteps))/\(ctx.maxSteps)"
            if pendingConfirm != nil {
                content.setStatus(text: "等待确认", color: .systemYellow, step: step,
                                  time: elapsed, showNewTask: false)
                content.setPhase(.confirm)
                content.setRunningGlow(false)
            } else {
                let title: String
                let color: NSColor
                switch status {
                case .running:
                    title = "执行中"; color = .systemBlue
                case .paused:
                    title = "已暂停 · Esc 或 ⌥. 恢复"; color = .systemYellow
                case .waitingConfirm:
                    title = fullAccess ? "执行中" : "等待确认"; color = .systemYellow
                case .stopping:
                    title = "正在停止"; color = .systemOrange
                case .done:
                    title = "已完成"; color = .systemGreen
                case .failed:
                    title = "失败"; color = .systemRed
                case .idle:
                    title = "准备中"; color = .systemGray
                }
                content.setStatus(text: title, color: color, step: step,
                                  time: elapsed, showNewTask: false)
                content.setPhase(.active)
                content.setFooter(status == .paused
                    ? "Esc 或 ⌥. 恢复（满 1 秒后） · Esc×2 急停 · ⌥Space 收起"
                    : activeFooter)
                content.setRunningGlow(status == .running)
            }
            content.setAppLine(currentAppLine(notes: ctx.session.notes))
            updateBorder()
        case .done(let info):
            content.setPhase(.finished)
            content.setRunningGlow(false)
            content.setStatus(text: info.title, color: info.color,
                              step: info.showSteps ? "steps \(info.steps)/\(info.maxSteps)" : "",
                              time: String(format: "%.1fs", info.elapsed), showNewTask: true)
            content.setFooter(footer(for: info))
            updateBorder()
        }
    }

    private func currentAppLine(notes: String) -> String {
        let front = NSWorkspace.shared.frontmostApplication
        let appName = front?.processIdentifier == ownPID ? nil : front?.localizedName
        let window = currentWindowTitle(from: notes)
        let parts = [appName, window].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? "" : "当前: " + parts.joined(separator: " · ")
    }

    private func currentWindowTitle(from notes: String) -> String? {
        let separators = CharacterSet(charactersIn: "；;\n")
        for part in notes.components(separatedBy: separators) {
            let trimmed = part.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("当前窗口：") {
                return String(trimmed.dropFirst("当前窗口：".count))
            }
        }
        return nil
    }

    // MARK: - Timeline

    private func handleLoopEvent(_ line: String) {
        log(line)
        guard let attributed = makeTimelineLine(line) else { return }
        ui { [weak self] in
            self?.content.appendTimeline(attributed)
        }
    }

    private func makeTimelineLine(_ line: String) -> NSAttributedString? {
        let style = paragraphStyle()
        func attrs(_ color: NSColor, bold: Bool = false) -> [NSAttributedString.Key: Any] {
            [
                .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: bold ? .semibold : .regular),
                .foregroundColor: color,
                .paragraphStyle: style,
            ]
        }
        func simple(_ text: String, _ color: NSColor, bold: Bool = false) -> NSAttributedString {
            NSAttributedString(string: text, attributes: attrs(color, bold: bold))
        }

        if line.hasPrefix("step ") { return nil }
        if line.hasPrefix("act ") {
            let body = String(line.dropFirst(4))
            let actionPart: String
            let resultPart: String
            if let range = body.range(of: " -> ", options: .backwards) {
                actionPart = String(body[..<range.lowerBound])
                resultPart = String(body[range.upperBound...])
            } else {
                actionPart = body
                resultPart = ""
            }
            actionCounter += 1
            let resultColor: NSColor
            if resultPart == "ok" {
                resultColor = .systemGreen
            } else if resultPart.hasPrefix("FAILED") {
                resultColor = .systemRed
            } else {
                resultColor = .systemYellow
            }
            let combined = NSMutableAttributedString()
            combined.append(NSAttributedString(string: String(format: "%2d  ", actionCounter),
                                               attributes: attrs(.tertiaryLabelColor)))
            combined.append(NSAttributedString(string: actionPart, attributes: attrs(.labelColor)))
            if !resultPart.isEmpty {
                combined.append(NSAttributedString(string: "  \(resultPart)",
                                                   attributes: attrs(resultColor, bold: resultPart == "ok")))
            }
            return combined
        }
        if line.hasPrefix("verify ok") { return simple(line, .systemGreen, bold: true) }
        if line.hasPrefix("verify failed") { return simple(line, .systemRed) }
        if line.hasPrefix("verify skipped") { return simple(line, .tertiaryLabelColor) }
        if line.hasPrefix("denied:") || line.hasPrefix("declined:") { return simple(line, .systemYellow) }
        if line.hasPrefix("no_effect:") { return simple(line, .systemYellow) }
        if line.hasPrefix("note:") || line.hasPrefix("plan:") { return simple(line, .secondaryLabelColor) }
        if line.hasPrefix("hint:") || line.hasPrefix("repeat note:") { return simple(line, .systemYellow) }
        if line.hasPrefix("resumed:") { return simple(line, .systemBlue) }
        if line.hasPrefix("no_progress") || line.hasPrefix("done blocked") {
            return simple(line, .systemOrange)
        }
        if line.hasPrefix("server error") || line.hasPrefix("stream error") ||
            line.hasPrefix("parse_error") || line.hasPrefix("invalid") ||
            line.hasPrefix("stale_target") || line.hasPrefix("no_frame")
        {
            return simple(line, .systemRed)
        }
        return simple(line, .secondaryLabelColor)
    }

    private func appendSystemLine(_ text: String, color: NSColor) {
        let style = paragraphStyle()
        let attributed = NSAttributedString(string: text, attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
            .foregroundColor: color,
            .paragraphStyle: style,
        ])
        content.appendTimeline(attributed)
    }

    private func paragraphStyle() -> NSParagraphStyle {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineSpacing = 3
        paragraph.lineBreakMode = .byCharWrapping
        return paragraph
    }

    // MARK: - Lifecycle

    private func ui(_ work: @escaping () -> Void) {
        if Thread.isMainThread {
            work()
        } else {
            DispatchQueue.main.async(execute: work)
        }
    }

    func shutdown() {
        if case .running(let ctx) = state {
            ctx.session.stop()
            ctx.confirmer.cancelPending()
            ctx.loop.stop()
            ctx.tap.stop()
            ctx.capturer.stop()
            ctx.runner.releaseHeld()
            ctx.client.cancel()
        }
        timer?.invalidate()
        timer = nil
        panel.orderOut(nil)
    }

    @objc private func resetPositionAction() {
        let defaults = UserDefaults.standard
        defaults.removeObject(forKey: defaultsXKey)
        defaults.removeObject(forKey: defaultsTopKey)
        positionPanelInitial()
        let height: CGFloat
        if case .idle = state {
            height = content.desiredIdleHeight()
        } else {
            height = PanelMetrics.activeHeight
        }
        resizePanel(to: height)
        savePosition()
    }

    @objc private func quitAction() {
        NSApp.terminate(nil)
    }
}

func log(_ line: String) {
    let ts = String(format: "%.3f", Date().timeIntervalSince1970)
    FileHandle.standardError.write(Data(("[\(ts)] " + line + "\n").utf8))
}
