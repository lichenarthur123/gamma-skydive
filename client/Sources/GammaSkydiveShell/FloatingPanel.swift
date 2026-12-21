import AppKit

enum PanelMetrics {
    static let width: CGFloat = 520
    static let activeHeight: CGFloat = 332
    static let idleMinHeight: CGFloat = 60
    static let idleMaxTextHeight: CGFloat = 72
    static let idleLeftInset: CGFloat = 22
}

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class DragGripView: NSView {
    override var isOpaque: Bool { false }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .openHand)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor(white: 1, alpha: 0.28).setFill()
        let radius: CGFloat = 1.1
        let spacing: CGFloat = 5.0
        let rows = 4
        let total = CGFloat(rows - 1) * spacing
        let startY = bounds.midY - total / 2
        for cx in [bounds.midX - 2.0, bounds.midX + 2.0] {
            for row in 0..<rows {
                let y = startY + CGFloat(row) * spacing
                NSBezierPath(ovalIn: NSRect(x: cx - radius, y: y - radius,
                                            width: radius * 2, height: radius * 2)).fill()
            }
        }
    }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }
}

final class RunningGlowView: NSView {
    private let sweep = CAGradientLayer()
    private let edge = CAGradientLayer()
    private let edgeMask = CAShapeLayer()
    private(set) var isAnimating = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = 16

        sweep.type = .axial
        sweep.startPoint = CGPoint(x: 0, y: 0.5)
        sweep.endPoint = CGPoint(x: 1, y: 0.5)
        sweep.colors = [
            NSColor.white.withAlphaComponent(0.0).cgColor,
            NSColor.white.withAlphaComponent(0.16).cgColor,
            NSColor.white.withAlphaComponent(0.0).cgColor,
        ]
        layer?.addSublayer(sweep)

        edge.type = .axial
        edge.startPoint = CGPoint(x: 0, y: 0)
        edge.endPoint = CGPoint(x: 1, y: 1)
        edge.colors = [
            NSColor.systemBlue.withAlphaComponent(0.0).cgColor,
            NSColor.systemBlue.withAlphaComponent(0.95).cgColor,
            NSColor.systemBlue.withAlphaComponent(0.0).cgColor,
        ]
        edge.locations = [0, 0.5, 1]
        edgeMask.fillColor = NSColor.clear.cgColor
        edgeMask.strokeColor = NSColor.white.cgColor
        edgeMask.lineWidth = 1.5
        edge.mask = edgeMask
        layer?.addSublayer(edge)

        isHidden = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setAnimating(_ on: Bool) {
        guard on != isAnimating else { return }
        isAnimating = on
        isHidden = !on
        if on {
            layoutSubtreeIfNeeded()
            applyAnimations()
        } else {
            sweep.removeAllAnimations()
            edge.removeAllAnimations()
        }
    }

    override func layout() {
        super.layout()
        let bandWidth = max(120, bounds.width * 0.4)
        sweep.frame = CGRect(x: -bandWidth, y: 0, width: bandWidth, height: bounds.height)
        edge.frame = bounds
        edgeMask.frame = bounds
        edgeMask.path = CGPath(roundedRect: bounds.insetBy(dx: 0.75, dy: 0.75),
                               cornerWidth: 15.5, cornerHeight: 15.5, transform: nil)
        if isAnimating { applyAnimations() }
    }

    private func applyAnimations() {
        sweep.removeAnimation(forKey: "sweep")
        edge.removeAnimation(forKey: "locations")
        guard bounds.width > 0, bounds.height > 0 else { return }
        let bandWidth = max(120, bounds.width * 0.4)

        let move = CABasicAnimation(keyPath: "position.x")
        move.fromValue = CGFloat(-bandWidth / 2)
        move.toValue = CGFloat(bounds.width + bandWidth / 2)
        move.duration = 2.2
        move.repeatCount = .infinity
        move.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        sweep.add(move, forKey: "sweep")

        let locations = CABasicAnimation(keyPath: "locations")
        locations.fromValue = [NSNumber(value: -1.0), NSNumber(value: -0.5), NSNumber(value: 0.0)]
        locations.toValue = [NSNumber(value: 1.0), NSNumber(value: 1.5), NSNumber(value: 2.0)]
        locations.duration = 2.4
        locations.repeatCount = .infinity
        edge.add(locations, forKey: "locations")
    }
}

final class ClosureButton: NSButton {
    var onClick: (() -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        self.title = title
        isBordered = false
        target = self
        action = #selector(clicked)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func clicked() { onClick?() }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

final class InputTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        let mods = event.modifierFlags.intersection([.shift, .option, .control, .command])
        if event.keyCode == 36 || event.keyCode == 76 {
            if mods == .shift {
                super.keyDown(with: event)
            } else if mods.isEmpty {
                onSubmit?()
            } else {
                super.keyDown(with: event)
            }
            return
        }
        if event.keyCode == 53 {
            onCancel?()
            return
        }
        super.keyDown(with: event)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        super.mouseDown(with: event)
    }
}

/// The single floating panel: an input bar at rest that expands into a
/// status + timeline area (or a confirmation card) while a task runs.
final class PanelContentView: NSView, NSTextViewDelegate {
    enum Phase: Equatable {
        case idle
        case active
        case confirm
        case finished
    }

    var onSubmit: ((String) -> Void)?
    var onModeToggle: (() -> Void)?
    var onConfirm: ((Bool) -> Void)?
    var onNewTask: (() -> Void)?
    var onCancel: (() -> Void)?
    var onTextChanged: (() -> Void)?

    private(set) var phase: Phase = .idle
    private(set) var mode: String = "dry_run"
    var fullAccess = false {
        didSet {
            setMode(mode)
            needsLayout = true
        }
    }

    private let effectView = NSVisualEffectView()
    private let glowView = RunningGlowView()
    private let dragGrip = DragGripView()
    private let inputContainer = NSView()
    private let inputScroll = NSScrollView()
    let inputTextView = InputTextView()
    private let placeholder = NSTextField(labelWithString: "交给 Gamma Skydive…")
    private let modeButton = ClosureButton(title: "dry_run")
    private let submitButton = ClosureButton(title: "↵")

    private let statusBar = NSView()
    private let statusDot = NSView()
    private let statusLabel = NSTextField(labelWithString: "")
    private let stepLabel = NSTextField(labelWithString: "")
    private let timeLabel = NSTextField(labelWithString: "")
    private let newTaskButton = ClosureButton(title: "新任务")
    private let divider = NSView()

    private let taskLabel = NSTextField(wrappingLabelWithString: "")
    private let appLabel = NSTextField(labelWithString: "")

    private let timelineScroll = NSScrollView()
    private let timelineView = NSTextView()
    private var timelineLines: [NSAttributedString] = []
    private let footerLabel = NSTextField(labelWithString: "")

    private let confirmContainer = NSView()
    private let confirmTitle = NSTextField(labelWithString: "需要确认")
    private let confirmPrompt = NSTextField(wrappingLabelWithString: "")
    private let denyButton = ClosureButton(title: "拒绝")
    private let allowButton = ClosureButton(title: "允许一次")

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.cornerRadius = 16
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor(white: 1, alpha: 0.14).cgColor
        appearance = NSAppearance(named: .darkAqua)
        buildViews()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func buildViews() {
        effectView.material = .hudWindow
        effectView.blendingMode = .behindWindow
        effectView.state = .active
        effectView.appearance = NSAppearance(named: .darkAqua)
        addSubview(effectView)
        addSubview(glowView)

        addSubview(inputContainer)
        configureInput()

        addSubview(statusBar)
        configureStatusBar()
        addSubview(divider)
        setUpDivider()

        addSubview(taskLabel)
        configureTaskLabel()
        addSubview(appLabel)
        configureAppLabel()
        addSubview(timelineScroll)
        configureTimeline()
        addSubview(footerLabel)
        configureFooter()
        addSubview(confirmContainer)
        configureConfirm()
        addSubview(dragGrip)

        applyVisibility()
    }

    // MARK: - Input

    private func configureInput() {
        inputScroll.drawsBackground = false
        inputScroll.hasVerticalScroller = false
        inputScroll.hasHorizontalScroller = false
        inputScroll.autohidesScrollers = true
        inputScroll.borderType = .noBorder
        inputScroll.documentView = inputTextView
        inputScroll.wantsLayer = true

        inputTextView.isEditable = true
        inputTextView.isSelectable = true
        inputTextView.isRichText = false
        inputTextView.drawsBackground = false
        inputTextView.textColor = .labelColor
        inputTextView.insertionPointColor = .labelColor
        inputTextView.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        inputTextView.textContainerInset = NSSize(width: 0, height: 0)
        inputTextView.textContainer?.lineFragmentPadding = 0
        inputTextView.isVerticallyResizable = true
        inputTextView.isHorizontallyResizable = false
        inputTextView.autoresizingMask = [.width]
        inputTextView.textContainer?.widthTracksTextView = true
        inputTextView.delegate = self
        inputTextView.onSubmit = { [weak self] in self?.submitInput() }
        inputTextView.onCancel = { [weak self] in self?.onCancel?() }
        inputContainer.addSubview(inputScroll)

        placeholder.font = NSFont.systemFont(ofSize: 15, weight: .regular)
        placeholder.textColor = .secondaryLabelColor
        placeholder.lineBreakMode = .byTruncatingTail
        placeholder.isBordered = false
        placeholder.drawsBackground = false
        inputContainer.addSubview(placeholder)

        modeButton.font = NSFont.monospacedSystemFont(ofSize: 11, weight: .medium)
        modeButton.onClick = { [weak self] in self?.onModeToggle?() }
        modeButton.toolTip = "点击切换 dry_run / drive（drive 会真实注入输入）"
        inputContainer.addSubview(modeButton)

        submitButton.font = NSFont.systemFont(ofSize: 15, weight: .medium)
        submitButton.contentTintColor = .secondaryLabelColor
        submitButton.toolTip = "开始执行 (Enter)"
        submitButton.onClick = { [weak self] in self?.submitInput() }
        inputContainer.addSubview(submitButton)
        setMode("dry_run")
    }

    func setMode(_ mode: String) {
        self.mode = mode
        let color: NSColor
        switch mode {
        case "drive": color = .systemOrange
        case "dry_run": color = .secondaryLabelColor
        default: color = .secondaryLabelColor
        }
        let title = fullAccess ? "\(mode)·全权" : mode
        modeButton.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: 11, weight: .medium),
                         .foregroundColor: color])
        needsLayout = true
    }

    private var modeButtonWidth: CGFloat {
        let width = ceil(modeButton.attributedTitle.size().width)
        return max(62, width + 14)
    }

    func setRunningGlow(_ on: Bool) {
        glowView.setAnimating(on)
    }

    var inputText: String { inputTextView.string }

    func clearInput() {
        inputTextView.string = ""
        placeholder.isHidden = false
    }

    func focusInput() {
        window?.makeFirstResponder(inputTextView)
        inputTextView.setSelectedRange(NSRange(location: inputTextView.string.utf16.count, length: 0))
    }

    private func submitInput() {
        let text = inputTextView.string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        onSubmit?(text)
    }

    func textDidChange(_ notification: Notification) {
        placeholder.isHidden = !inputTextView.string.isEmpty
        onTextChanged?()
    }

    private func measuredTextHeight(forWidth width: CGFloat) -> CGFloat {
        guard let lm = inputTextView.layoutManager, let tc = inputTextView.textContainer else { return 18 }
        let oldFrame = inputTextView.frame
        inputTextView.frame = NSRect(x: 0, y: 0, width: max(10, width),
                                      height: max(oldFrame.height, 18))
        tc.containerSize = NSSize(width: max(10, width), height: CGFloat.greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        inputTextView.frame = oldFrame
        return max(18, ceil(used))
    }

    private func inputTextWidth() -> CGFloat {
        let width = bounds.width
        let submitX = width - 16 - 28
        let modeX = submitX - 6 - modeButtonWidth
        return max(40, modeX - 8 - PanelMetrics.idleLeftInset)
    }

    func desiredIdleHeight() -> CGFloat {
        let measured = measuredTextHeight(forWidth: inputTextWidth())
        let textH = min(measured, PanelMetrics.idleMaxTextHeight)
        return max(PanelMetrics.idleMinHeight, textH + 24)
    }

    // MARK: - Status bar and timeline

    private func configureStatusBar() {
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = 4
        statusDot.layer?.backgroundColor = NSColor.systemGray.cgColor
        statusBar.addSubview(statusDot)

        statusLabel.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        statusLabel.textColor = .labelColor
        statusLabel.lineBreakMode = .byTruncatingTail
        statusLabel.isBordered = false
        statusLabel.drawsBackground = false
        statusBar.addSubview(statusLabel)

        stepLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        stepLabel.textColor = .secondaryLabelColor
        stepLabel.isBordered = false
        stepLabel.drawsBackground = false
        statusBar.addSubview(stepLabel)

        timeLabel.font = NSFont.monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
        timeLabel.textColor = .secondaryLabelColor
        timeLabel.isBordered = false
        timeLabel.drawsBackground = false
        statusBar.addSubview(timeLabel)

        newTaskButton.attributedTitle = NSAttributedString(
            string: "新任务",
            attributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .medium),
                         .foregroundColor: NSColor.controlAccentColor])
        newTaskButton.onClick = { [weak self] in self?.onNewTask?() }
        newTaskButton.isHidden = true
        statusBar.addSubview(newTaskButton)
    }

    private func setUpDivider() {
        divider.wantsLayer = true
        divider.layer?.backgroundColor = NSColor(white: 1, alpha: 0.12).cgColor
    }

    private func configureTaskLabel() {
        taskLabel.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        taskLabel.textColor = .secondaryLabelColor
        taskLabel.maximumNumberOfLines = 2
        taskLabel.lineBreakMode = .byTruncatingTail
        taskLabel.cell?.wraps = true
        taskLabel.cell?.truncatesLastVisibleLine = true
        taskLabel.isBordered = false
        taskLabel.drawsBackground = false
    }

    private func configureAppLabel() {
        appLabel.font = NSFont.systemFont(ofSize: 11.5, weight: .regular)
        appLabel.textColor = .tertiaryLabelColor
        appLabel.lineBreakMode = .byTruncatingMiddle
        appLabel.isBordered = false
        appLabel.drawsBackground = false
    }

    private func configureTimeline() {
        timelineScroll.drawsBackground = false
        timelineScroll.hasVerticalScroller = true
        timelineScroll.autohidesScrollers = true
        timelineScroll.scrollerStyle = .overlay
        timelineScroll.borderType = .noBorder
        timelineScroll.documentView = timelineView

        timelineView.isEditable = false
        timelineView.isSelectable = false
        timelineView.drawsBackground = false
        timelineView.textContainerInset = NSSize(width: 0, height: 2)
        timelineView.textContainer?.lineFragmentPadding = 0
        timelineView.isVerticallyResizable = true
        timelineView.isHorizontallyResizable = false
        timelineView.autoresizingMask = [.width]
        timelineView.textContainer?.widthTracksTextView = true
    }

    private func configureFooter() {
        footerLabel.font = NSFont.systemFont(ofSize: 11, weight: .regular)
        footerLabel.textColor = .tertiaryLabelColor
        footerLabel.lineBreakMode = .byTruncatingTail
        footerLabel.isBordered = false
        footerLabel.drawsBackground = false
    }

    private func configureConfirm() {
        confirmTitle.font = NSFont.systemFont(ofSize: 13, weight: .semibold)
        confirmTitle.textColor = .systemYellow
        confirmTitle.isBordered = false
        confirmTitle.drawsBackground = false
        confirmContainer.addSubview(confirmTitle)

        confirmPrompt.font = NSFont.systemFont(ofSize: 13, weight: .regular)
        confirmPrompt.textColor = .labelColor
        confirmPrompt.maximumNumberOfLines = 4
        confirmPrompt.lineBreakMode = .byTruncatingTail
        confirmPrompt.cell?.wraps = true
        confirmPrompt.cell?.truncatesLastVisibleLine = true
        confirmPrompt.isBordered = false
        confirmPrompt.drawsBackground = false
        confirmContainer.addSubview(confirmPrompt)

        denyButton.title = "拒绝"
        denyButton.font = NSFont.systemFont(ofSize: 12.5, weight: .regular)
        denyButton.isBordered = true
        denyButton.bezelStyle = .rounded
        denyButton.onClick = { [weak self] in self?.onConfirm?(false) }
        confirmContainer.addSubview(denyButton)

        allowButton.title = "允许一次"
        allowButton.font = NSFont.systemFont(ofSize: 12.5, weight: .semibold)
        allowButton.isBordered = true
        allowButton.bezelStyle = .rounded
        allowButton.onClick = { [weak self] in self?.onConfirm?(true) }
        confirmContainer.addSubview(allowButton)
    }

    // MARK: - Updates

    func setPhase(_ newPhase: Phase) {
        guard phase != newPhase else { return }
        phase = newPhase
        if newPhase != .active { glowView.setAnimating(false) }
        applyVisibility()
        needsLayout = true
    }

    private func applyVisibility() {
        let idle = phase == .idle
        inputContainer.isHidden = !idle
        statusBar.isHidden = idle
        divider.isHidden = idle
        taskLabel.isHidden = idle
        appLabel.isHidden = idle
        timelineScroll.isHidden = idle || phase == .confirm
        footerLabel.isHidden = idle
        confirmContainer.isHidden = phase != .confirm
    }

    func setTask(_ text: String) {
        taskLabel.stringValue = text
    }

    func setAppLine(_ text: String) {
        appLabel.stringValue = text
        appLabel.isHidden = phase == .idle || text.isEmpty
    }

    func setFooter(_ text: String) {
        footerLabel.stringValue = text
    }

    func setStatus(text: String, color: NSColor, step: String, time: String, showNewTask: Bool) {
        statusLabel.stringValue = text
        statusDot.layer?.backgroundColor = color.cgColor
        stepLabel.stringValue = step
        timeLabel.stringValue = time
        newTaskButton.isHidden = !showNewTask
        needsLayout = true
    }

    func setConfirm(prompt: String) {
        confirmPrompt.stringValue = prompt
    }

    func setBorder(_ color: NSColor?) {
        let resolved = color ?? NSColor(white: 1, alpha: 0.14)
        layer?.borderColor = resolved.cgColor
    }

    func clearTimeline() {
        timelineLines.removeAll()
        timelineView.textStorage?.setAttributedString(NSAttributedString())
        updateTimelineLayout()
    }

    func appendTimeline(_ line: NSAttributedString) {
        timelineLines.append(line)
        if timelineLines.count > 240 {
            timelineLines.removeFirst(timelineLines.count - 240)
        }
        rebuildTimeline()
    }

    private func rebuildTimeline() {
        let combined = NSMutableAttributedString()
        let separator = NSAttributedString(string: "\n", attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11.5, weight: .regular),
        ])
        for (index, line) in timelineLines.enumerated() {
            if index > 0 { combined.append(separator) }
            combined.append(line)
        }
        timelineView.textStorage?.setAttributedString(combined)
        updateTimelineLayout()
        scrollTimelineToBottom()
    }

    func updateTimelineLayout() {
        let width = max(10, timelineScroll.contentSize.width)
        guard let tc = timelineView.textContainer, let lm = timelineView.layoutManager else { return }
        timelineView.frame = NSRect(x: 0, y: 0, width: width, height: max(timelineView.frame.height, 10))
        tc.containerSize = NSSize(width: width, height: CGFloat.greatestFiniteMagnitude)
        lm.ensureLayout(for: tc)
        let used = lm.usedRect(for: tc).height
        let height = max(used + 6, timelineScroll.contentSize.height)
        timelineView.frame = NSRect(x: 0, y: 0, width: width, height: height)
    }

    private func scrollTimelineToBottom() {
        let contentHeight = timelineScroll.contentSize.height
        let maxY = max(0, timelineView.frame.height - contentHeight)
        timelineScroll.contentView.scroll(to: NSPoint(x: 0, y: maxY))
        timelineScroll.reflectScrolledClipView(timelineScroll.contentView)
    }

    // MARK: - Layout

    override func layout() {
        super.layout()
        effectView.frame = bounds
        glowView.frame = bounds
        dragGrip.frame = NSRect(x: 4, y: 0, width: 12, height: bounds.height)
        switch phase {
        case .idle:
            layoutIdle()
        default:
            layoutActive()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === dragGrip { return hit }
        if hit === effectView || hit === glowView || hit === divider || hit === statusBar ||
            hit === statusDot || hit === statusLabel || hit === stepLabel || hit === timeLabel ||
            hit === taskLabel || hit === appLabel || hit === footerLabel || hit === confirmContainer ||
            hit === confirmTitle || hit === confirmPrompt
        {
            return self
        }
        if hit === inputContainer || hit === inputScroll || hit === placeholder {
            return inputTextView
        }
        return hit
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.performDrag(with: event)
    }

    private func layoutIdle() {
        let W = bounds.width
        let H = bounds.height
        inputContainer.frame = bounds

        let textWidth = inputTextWidth()
        let measured = measuredTextHeight(forWidth: textWidth)
        let textH = min(measured, PanelMetrics.idleMaxTextHeight)
        let topInset: CGFloat = 12

        inputScroll.frame = NSRect(x: PanelMetrics.idleLeftInset, y: H - topInset - textH,
                                   width: textWidth, height: textH)
        inputTextView.frame.size.width = textWidth
        inputTextView.frame.size.height = max(textH, inputTextView.frame.height)
        inputTextView.textContainer?.containerSize = NSSize(width: textWidth,
                                                            height: CGFloat.greatestFiniteMagnitude)
        placeholder.frame = NSRect(x: PanelMetrics.idleLeftInset, y: H - topInset - 18,
                                   width: textWidth, height: 18)

        let submitX = W - 16 - 28
        submitButton.frame = NSRect(x: submitX, y: (H - 24) / 2, width: 28, height: 24)
        let modeW = modeButtonWidth
        let modeX = submitX - 6 - modeW
        modeButton.frame = NSRect(x: modeX, y: (H - 20) / 2, width: modeW, height: 20)
    }

    private func layoutActive() {
        let W = bounds.width
        let H = bounds.height
        let headerH: CGFloat = 48

        statusBar.frame = NSRect(x: 0, y: H - headerH, width: W, height: headerH)
        layoutStatusBar(width: W, height: headerH)

        divider.frame = NSRect(x: 0, y: H - headerH - 1, width: W, height: 1)

        let contentTop = H - headerH - 1
        let side: CGFloat = 16
        let taskTop = contentTop - 12
        taskLabel.frame = NSRect(x: side, y: taskTop - 34, width: W - 2 * side, height: 34)
        appLabel.frame = NSRect(x: side, y: taskTop - 34 - 4 - 15, width: W - 2 * side, height: 15)

        let processTop = taskTop - 34 - 4 - 15 - 10
        let footerH: CGFloat = 16
        let bottomPad: CGFloat = 9
        let processBottom = bottomPad + footerH + 6
        let processRect = NSRect(x: side, y: processBottom, width: W - 2 * side,
                                 height: max(40, processTop - processBottom))
        footerLabel.frame = NSRect(x: side, y: bottomPad, width: W - 2 * side, height: footerH)

        timelineScroll.frame = processRect
        confirmContainer.frame = processRect

        if phase == .confirm {
            layoutConfirm(in: confirmContainer.bounds)
        } else {
            updateTimelineLayout()
        }
    }

    private func layoutStatusBar(width W: CGFloat, height H: CGFloat) {
        statusDot.frame = NSRect(x: 26, y: (H - 8) / 2, width: 8, height: 8)

        let rightEdge = W - 16
        if !newTaskButton.isHidden {
            newTaskButton.sizeToFit()
            let w = max(44, ceil(newTaskButton.frame.width) + 8)
            newTaskButton.frame = NSRect(x: rightEdge - w, y: (H - 20) / 2, width: w, height: 20)
        }
        let trailing = newTaskButton.isHidden ? rightEdge : newTaskButton.frame.minX - 10

        timeLabel.sizeToFit()
        let timeW = ceil(timeLabel.frame.width)
        timeLabel.frame = NSRect(x: trailing - timeW, y: (H - 15) / 2, width: timeW, height: 15)

        stepLabel.sizeToFit()
        let stepW = ceil(stepLabel.frame.width)
        let stepX = timeLabel.frame.minX - 10 - stepW
        stepLabel.frame = NSRect(x: stepX, y: (H - 15) / 2, width: stepW, height: 15)

        let statusX: CGFloat = 42
        let statusW = max(20, stepX - 10 - statusX)
        statusLabel.frame = NSRect(x: statusX, y: (H - 18) / 2, width: statusW, height: 18)
    }

    private func layoutConfirm(in bounds: NSRect) {
        let W = bounds.width
        let H = bounds.height
        let pad: CGFloat = 12
        confirmTitle.frame = NSRect(x: pad, y: H - pad - 18, width: W - 2 * pad, height: 18)
        let buttonH: CGFloat = 28
        let allowW: CGFloat = 96
        let denyW: CGFloat = 76
        let buttonY: CGFloat = pad
        allowButton.frame = NSRect(x: W - pad - allowW, y: buttonY, width: allowW, height: buttonH)
        denyButton.frame = NSRect(x: allowButton.frame.minX - 8 - denyW, y: buttonY,
                                  width: denyW, height: buttonH)
        let promptTop = confirmTitle.frame.minY - 8
        let promptBottom = buttonY + buttonH + 10
        let promptH = max(18, promptTop - promptBottom)
        confirmPrompt.frame = NSRect(x: pad, y: promptTop - promptH, width: W - 2 * pad, height: promptH)
    }
}
