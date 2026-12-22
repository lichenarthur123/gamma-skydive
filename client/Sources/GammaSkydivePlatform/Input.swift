import ApplicationServices
import CoreGraphics
import Foundation
import GammaSkydiveCore

/// Every event we post carries this tag so the input tap ignores it.
public enum Skydive {
    public static let eventTag: Int64 = 0x05C7_D1FE
}

public enum PostError: Error, CustomStringConvertible, Equatable {
    case createFailed(String)
    case noPermission

    public var description: String {
        switch self {
        case .createFailed(let k): return "could not create \(k) event"
        case .noPermission: return "no permission to post events (Accessibility)"
        }
    }
}

public enum KeyCodes {
    public static let map: [String: CGKeyCode] = [
        "a": 0x00, "s": 0x01, "d": 0x02, "f": 0x03, "h": 0x04, "g": 0x05, "z": 0x06, "x": 0x07,
        "c": 0x08, "v": 0x09, "b": 0x0B, "q": 0x0C, "w": 0x0D, "e": 0x0E, "r": 0x0F, "y": 0x10,
        "t": 0x11, "1": 0x12, "2": 0x13, "3": 0x14, "4": 0x15, "6": 0x16, "5": 0x17, "=": 0x18,
        "9": 0x19, "7": 0x1A, "-": 0x1B, "8": 0x1C, "0": 0x1D, "]": 0x1E, "o": 0x1F, "u": 0x20,
        "[": 0x21, "i": 0x22, "p": 0x23, "l": 0x25, "j": 0x26, "'": 0x27, "k": 0x28, ";": 0x29,
        "\\": 0x2A, ",": 0x2B, "/": 0x2C, "n": 0x2D, "m": 0x2E, ".": 0x2F, "tab": 0x30,
        "space": 0x31, "`": 0x32, "delete": 0x33, "backspace": 0x33, "escape": 0x35, "esc": 0x35, "return": 0x24,
        "enter": 0x24,
        "cmd": 0x37, "command": 0x37, "shift": 0x38, "capslock": 0x39,
        "alt": 0x3A, "option": 0x3A, "ctrl": 0x3B, "control": 0x3B,
        "left": 0x7B, "right": 0x7C, "down": 0x7D, "up": 0x7E,
        "home": 0x73, "end": 0x77, "pageup": 0x74, "pagedown": 0x79,
        "f1": 0x7A, "f2": 0x78, "f3": 0x63, "f4": 0x76, "f5": 0x60, "f6": 0x61,
        "f7": 0x62, "f8": 0x64, "f9": 0x65, "f10": 0x6D, "f11": 0x67, "f12": 0x6F,
    ]
}

public final class CGEventPoster {
    private let source: CGEventSource?
    private var lastPoint = CGPoint.zero

    public init() {
        source = CGEventSource(stateID: .privateState)
        source?.userData = Skydive.eventTag
        source?.localEventsSuppressionInterval = 0
    }

    public static var canPost: Bool { CGPreflightPostEventAccess() }

    private func mouseTypes(_ b: MouseButton) -> (down: CGEventType, up: CGEventType, drag: CGEventType, cg: CGMouseButton) {
        switch b {
        case .left: return (.leftMouseDown, .leftMouseUp, .leftMouseDragged, .left)
        case .right: return (.rightMouseDown, .rightMouseUp, .rightMouseDragged, .right)
        case .middle: return (.otherMouseDown, .otherMouseUp, .otherMouseDragged, .center)
        }
    }

    private func tag(_ ev: CGEvent, flags: UInt64) {
        ev.setIntegerValueField(.eventSourceUserData, value: Skydive.eventTag)
        ev.flags = CGEventFlags(rawValue: flags)
    }

    public func post(_ e: OSEvent) throws {
        let point = (e.x != nil && e.y != nil) ? CGPoint(x: e.x!, y: e.y!) : lastPoint
        switch e.kind {
        case .sleep:
            if e.ms > 0 { usleep(useconds_t(e.ms) * 1000) }

        case .mouseMove, .mouseDown, .mouseUp, .mouseDrag:
            let t = mouseTypes(e.button)
            let type: CGEventType
            switch e.kind {
            case .mouseMove: type = .mouseMoved
            case .mouseDown: type = t.down
            case .mouseUp: type = t.up
            default: type = t.drag
            }
            guard let ev = CGEvent(mouseEventSource: source, mouseType: type,
                                   mouseCursorPosition: point, mouseButton: t.cg)
            else { throw PostError.createFailed(e.kind.rawValue) }
            if e.kind == .mouseDown || e.kind == .mouseUp {
                ev.setIntegerValueField(.mouseEventClickState, value: Int64(e.clickState))
            }
            tag(ev, flags: e.flags)
            ev.post(tap: .cghidEventTap)
            lastPoint = point

        case .keyDown, .keyUp:
            guard let key = e.key, let code = KeyCodes.map[key.lowercased()],
                  let ev = CGEvent(keyboardEventSource: source, virtualKey: code, keyDown: e.kind == .keyDown)
            else { throw PostError.createFailed(e.kind.rawValue) }
            tag(ev, flags: e.flags)
            ev.post(tap: .cghidEventTap)

        case .unicode:
            // A multi-character payload on one CGEvent is consumed as its first
            // character by many AppKit controls; post one character per pair.
            for ch in e.text ?? "" {
                let units = Array(String(ch).utf16)
                for down in [true, false] {
                    guard let ev = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else {
                        throw PostError.createFailed("unicode")
                    }
                    units.withUnsafeBufferPointer {
                        ev.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress)
                    }
                    tag(ev, flags: e.flags)
                    ev.post(tap: .cghidEventTap)
                }
                usleep(1000)
            }

        case .scroll:
            guard let ev = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 2,
                                   wheel1: Int32(e.dy), wheel2: Int32(e.dx), wheel3: 0)
            else { throw PostError.createFailed("scroll") }
            ev.location = point
            tag(ev, flags: e.flags)
            ev.post(tap: .cghidEventTap)
        }
    }
}

/// Runs actions: AX first for elements, real HID events otherwise.
public final class MacActionRunner: ActionRunner {
    public enum Mode: String {
        case dryRun = "dry_run"
        case drive
    }

    /// Roles whose value is a whole line, so writing a new value means replacing it.
    private static let singleLineRoles: Set<String> = ["AXTextField", "AXSearchField", "AXComboBox"]

    public var mode: Mode
    public var onShow: ((Action, CGRect?) -> Void)?
    public private(set) var plannedCount = 0

    private let config: Config
    private let clock: SessionClock
    private let ax: AXElementSource
    private let poster: CGEventPoster?
    private var held = HeldState()

    public init(config: Config, clock: SessionClock, ax: AXElementSource, mode: Mode) {
        self.config = config
        self.clock = clock
        self.ax = ax
        self.mode = mode
        self.poster = mode == .dryRun ? nil : CGEventPoster()
    }

    public func run(_ action: Action, frame: Frame, table: ElementTable) async -> ActionResult {
        switch action.verb {
        case .wait:
            let ms = max(0, action.ms ?? 0)
            if mode == .drive { try? await Task.sleep(nanoseconds: UInt64(ms) * 1_000_000) }
            return .ok("noop", ms: 0)

        case .say, .done, .fail:
            return .ok("noop", ms: 0)

        case .open:
            return open(action)

        case .point:
            if let n = action.elementNumber, let e = table.resolve(n) {
                onShow?(action, CGRect(x: e.box[0], y: e.box[1], width: e.box[2], height: e.box[3]))
            } else if case .point(let p)? = action.target {
                onShow?(action, CGRect(x: p.x, y: p.y, width: 0, height: 0))
            }
            return .ok("overlay", ms: 0)

        default:
            break
        }

        if let n = action.elementNumber {
            guard let element = table.resolve(n) else { return .failed("stale_target") }
            guard let node = ax.node(table: table.id, n: n) else { return .failed("stale_target") }
            if let why = ElementCheck.changed(expected: element.snapshot, now: snapshot(node, frame: frame)) {
                return .failed("stale_target: \(why)")
            }
            if !element.enabled && action.verb != .focus {
                return .failed("element_disabled")
            }
            return await elementAction(action, element: element, node: node, frame: frame)
        }

        // Text and chords without an element target go to whatever is focused.
        switch action.verb {
        case .type:
            guard action.text != nil else { return .failed("bad_command") }
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            return runPoint(action, frame: frame)
        case .append:
            guard action.text != nil else { return .failed("bad_command") }
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            return runPoint(action, frame: frame)
        case .select:
            return .failed("bad_command")
        case .press:
            guard action.keys != nil else { return .failed("bad_command") }
            return runPoint(action, frame: frame)
        default:
            guard action.target != nil else { return .failed("bad_command") }
            return runPoint(action, frame: frame)
        }
    }

    public func releaseHeld() {
        let events = EventPlanner.releaseAll(&held)
        guard !events.isEmpty else { return }
        if mode == .drive { try? post(events) }
    }

    private func elementAction(_ action: Action, element: Element, node: AXNode, frame: Frame) async -> ActionResult {
        switch action.verb {
        case .focus:
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            if node.set(kAXFocusedAttribute, kCFBooleanTrue) { return .ok("ax-focus", ms: 0) }
            return runPoint(clickAction(.click, element: element, button: .left, count: 1), frame: frame)

        case .click, .double, .right:
            if mode == .dryRun {
                _ = runPoint(clickAction(action.verb, element: element,
                                         button: action.button ?? (action.verb == .right ? .right : .left),
                                         count: action.verb == .double ? 2 : (action.count ?? 1)), frame: frame)
                return .ok("dry-run", ms: 0)
            }
            if config.input.axFirst, action.verb == .click, (action.count ?? 1) == 1,
               (action.button ?? .left) == .left, node.isPressable, node.actions.contains(kAXPressAction),
               !ElementRole.focusRoles.contains(ElementRole.normalize(node.role)),
               node.perform(kAXPressAction)
            {
                return .ok("ax-press", ms: 0)
            }
            return runPoint(clickAction(action.verb, element: element,
                                        button: action.button ?? (action.verb == .right ? .right : .left),
                                        count: action.verb == .double ? 2 : (action.count ?? 1)), frame: frame)

        case .type:
            guard let text = action.text else { return .failed("bad_command") }
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            if let via = typeIntoElement(node, text: text) { return .ok(via, ms: 0) }
            guard node.set(kAXFocusedAttribute, kCFBooleanTrue) else { return .failed("type_failed") }
            if Self.singleLineRoles.contains(node.role) {
                // AX writes were rejected; select the old value before typing so
                // the keyboard fallback replaces it instead of appending.
                let selectAll = runPoint(Action(verb: .press, keys: ["cmd", "a"]), frame: frame)
                if selectAll.error != nil { return selectAll }
            }
            return runPoint(Action(verb: .type, text: text), frame: frame)

        case .append:
            guard let text = action.text else { return .failed("bad_command") }
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            // The caret is moved to the end by the event plan, so existing
            // content is preserved instead of being replaced like `type`.
            guard node.set(kAXFocusedAttribute, kCFBooleanTrue) else {
                return .failed("append_failed: focus")
            }
            return runPoint(Action(verb: .append, text: text), frame: frame)

        case .select:
            guard let option = action.text else { return .failed("bad_command") }
            if mode == .dryRun { return .ok("dry-run", ms: 0) }
            if let why = node.selectOption(option) { return .failed("select_not_found: \(why)") }
            if mode == .drive, node.role == "AXComboBox" {
                // Some comboboxes take the AX value without applying it to the
                // document (TextEdit's font size); focus and Return commit it.
                let clicked = runPoint(clickAction(.click, element: element, button: .left, count: 1),
                                       frame: frame)
                if clicked.error != nil { return clicked }
                let commit = runPoint(Action(verb: .press, keys: ["return"]), frame: frame)
                if commit.error != nil { return commit }
                return .ok("ax-select+commit", ms: 0)
            }
            return .ok("ax-select", ms: 0)

        case .press:
            guard let keys = action.keys else { return .failed("bad_command") }
            if mode == .drive, keys.count == 1, ["return", "escape"].contains(keys[0].lowercased()),
               let focused = AXNode.application(pid: element.pid).focused
            {
                let axAction = keys[0].lowercased() == "return" ? kAXConfirmAction : kAXCancelAction
                if focused.actions.contains(axAction), focused.perform(axAction) {
                    return .ok("ax-confirm", ms: 0)
                }
            }
            return runPoint(Action(verb: .press, keys: keys), frame: frame)

        case .scroll:
            // Browser chrome (tabs, address bar, bookmarks) sits in the top
            // strip; wheel events there never reach the page, so fall back to
            // the viewport center when the picked element is in that strip.
            let topChrome = element.center[1] < 140
            let point = topChrome
                ? Point(frame.width / 2, frame.height / 2)
                : Point(Int(element.center[0].rounded()), Int(element.center[1].rounded()))
            return runPoint(Action(verb: .scroll, target: .point(point), dy: action.dy), frame: frame)

        default:
            return .failed("bad_command")
        }
    }

    private func clickAction(_ verb: Verb, element: Element, button: MouseButton, count: Int) -> Action {
        let point = Point(Int(element.center[0].rounded()), Int(element.center[1].rounded()))
        return Action(verb: verb, target: .point(point), button: button, count: count)
    }

    private func runPoint(_ action: Action, frame: Frame) -> ActionResult {
        var local = held
        let events = EventPlanner.plan(action, mapping: frame.mapping, held: &local,
                                       hoverMS: config.input.clickHoverMS,
                                       holdMS: config.input.clickHoldMS)
        plannedCount += events.count
        if mode == .dryRun {
            return .ok(events.isEmpty ? "noop" : "dry-run", ms: 0)
        }
        guard action.verb != .open else { return .failed("bad_command") }
        do {
            try post(events)
        } catch {
            releaseHeld()
            return .failed("\(error)", via: "hid-events")
        }
        return .ok(events.isEmpty ? "noop" : "hid-events", ms: 0)
    }

    private func post(_ events: [OSEvent]) throws {
        guard let poster else { throw PostError.noPermission }
        for e in events {
            try poster.post(e)
            updateHeld(e)
        }
    }

    private func updateHeld(_ e: OSEvent) {
        switch e.kind {
        case .keyDown:
            if let k = e.key, !held.keys.contains(k) { held.keys.append(k) }
        case .keyUp:
            held.keys.removeAll { $0 == e.key }
        case .mouseDown:
            held.button = e.button
        case .mouseUp:
            held.button = nil
        default:
            break
        }
    }

    private func typeIntoElement(_ node: AXNode, text: String) -> String? {
        guard !text.isEmpty else { return nil }
        let before = Self.contentBefore(node.value ?? "", placeholder: node.placeholder)
        // A single-line field holds exactly one value, so `type` replaces it.
        // Relying on the selection leaves stale text behind when the app has
        // not preselected the whole value (Finder's inline rename selects the
        // base name only), and the append fallback then stacks suffixes.
        if Self.singleLineRoles.contains(node.role), node.isSettable(kAXValueAttribute),
           node.set(kAXValueAttribute, text as CFString) {
            if node.isSecure { return "ax-value" }
            if inserted(node, text: text, before: before) { return "ax-value" }
        }
        if node.isSettable(kAXSelectedTextAttribute), node.set(kAXSelectedTextAttribute, text as CFString) {
            if node.isSecure { return "ax-insert" }
            if inserted(node, text: text, before: before) { return "ax-insert" }
        }
        let next = (before == "\n" || before == "\r\n") && !text.hasPrefix("\n") ? text : before + text
        if node.isSettable(kAXValueAttribute), node.set(kAXValueAttribute, next as CFString) {
            if node.isSecure { return "ax-value" }
            if inserted(node, text: text, before: before) { return "ax-value" }
        }
        return nil
    }

    /// Web editors (Feishu/Lark) expose their placeholder text through
    /// `AXValue` on an empty textarea; treating it as content would prepend
    /// placeholder copies to every `type #N` write.
    static func contentBefore(_ raw: String, placeholder: String) -> String {
        ElementRole.displayValue(raw, placeholder: placeholder)
    }

    private func inserted(_ node: AXNode, text: String, before: String) -> Bool {
        let deadline = Date().addingTimeInterval(Double(config.input.axTypeSettleMS) / 1000)
        while Date() < deadline {
            let after = node.value ?? ""
            if after != before && after.contains(text) { return true }
            usleep(10_000)
        }
        return false
    }

    private func snapshot(_ node: AXNode, frame: Frame) -> ElementSnapshot? {
        guard let g = node.frame else { return nil }
        let min = frame.mapping.toShot(Double(g.minX), Double(g.minY)) ?? (0, 0)
        let max = frame.mapping.toShot(Double(g.maxX), Double(g.maxY)) ?? (0, 0)
        let name = [node.title, node.label, node.identifier].first(where: { !$0.isEmpty })
            ?? node.inheritedLabel()
        return ElementSnapshot(
            pid: node.pid,
            role: ElementRole.normalize(node.role),
            label: String(name.prefix(64)),
            box: [Double(min.x), Double(min.y), Double(max.x - min.x), Double(max.y - min.y)]
        )
    }

    private func open(_ action: Action) -> ActionResult {
        guard let name = action.text, let target = OpenTarget.resolve(name) else {
            return .failed("open_not_found")
        }
        if mode == .dryRun { return .ok("dry-run", ms: 0) }
        if let err = AppLauncher.open(target, activate: mode == .drive) {
            return .failed(err, via: "workspace")
        }
        return .ok("workspace", ms: 0)
    }
}
