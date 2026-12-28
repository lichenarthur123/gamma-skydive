import Foundation

/// One OS input event. Pure value, so dry-run, tests and the live poster see
/// exactly the same plan.
public struct OSEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case mouseMove = "mouse_move"
        case mouseDown = "mouse_down"
        case mouseUp = "mouse_up"
        case mouseDrag = "mouse_drag"
        case keyDown = "key_down"
        case keyUp = "key_up"
        case scroll
        case unicode
        case sleep
    }

    public var kind: Kind
    public var x: Double?
    public var y: Double?
    public var button: MouseButton
    public var clickState: Int
    public var key: String?
    public var flags: UInt64
    public var text: String?
    public var dx: Int
    public var dy: Int
    public var ms: Int

    public init(_ kind: Kind, x: Double? = nil, y: Double? = nil, button: MouseButton = .left,
                clickState: Int = 1, key: String? = nil, flags: UInt64 = 0, text: String? = nil,
                dx: Int = 0, dy: Int = 0, ms: Int = 0)
    {
        self.kind = kind
        self.x = x
        self.y = y
        self.button = button
        self.clickState = clickState
        self.key = key
        self.flags = flags
        self.text = text
        self.dx = dx
        self.dy = dy
        self.ms = ms
    }

    public var describe: String {
        let fl = flags != 0 ? " flags=0x\(String(flags, radix: 16))" : ""
        switch kind {
        case .mouseMove, .mouseDown, .mouseUp, .mouseDrag:
            let at = (x != nil && y != nil) ? String(format: "%.1f,%.1f", x!, y!) : "cursor"
            let btn = kind == .mouseMove ? "" : " \(button.rawValue)"
            let n = (kind == .mouseDown || kind == .mouseUp) && clickState > 1 ? " n=\(clickState)" : ""
            return "\(kind.rawValue)(\(at))\(btn)\(n)\(fl)"
        case .keyDown, .keyUp:
            return "\(kind.rawValue)(\(key ?? "?"))\(fl)"
        case .scroll:
            return String(format: "scroll(%.1f,%.1f dx=%d dy=%d)", x ?? 0, y ?? 0, dx, dy)
        case .unicode:
            let t = text ?? ""
            return "unicode(\"\(t.prefix(40))\(t.count > 40 ? "..." : "")\")"
        case .sleep:
            return "sleep(\(ms)ms)"
        }
    }
}

/// Keys and mouse button the agent is holding, in press order.
public struct HeldState: Equatable, Sendable {
    public var keys: [String] = []
    public var button: MouseButton?

    public init() {}

    public var modifiers: [String] { keys.filter(KeyFlags.isModifier) }
    public var flags: UInt64 { KeyFlags.flags(for: modifiers) }
    public var isEmpty: Bool { keys.isEmpty && button == nil }
    public var names: [String] { keys + (button.map { ["mouse_\($0.rawValue)"] } ?? []) }
}

public enum KeyFlags {
    public static let shift: UInt64 = 0x0002_0000
    public static let control: UInt64 = 0x0004_0000
    public static let option: UInt64 = 0x0008_0000
    public static let command: UInt64 = 0x0010_0000

    public static let modifiers: Set<String> = ["cmd", "command", "ctrl", "control", "alt", "option", "shift"]

    public static func isModifier(_ k: String) -> Bool {
        modifiers.contains(k.lowercased())
    }

    public static func flags(for keys: [String]) -> UInt64 {
        var f: UInt64 = 0
        for k in keys {
            switch k.lowercased() {
            case "shift": f |= shift
            case "ctrl", "control": f |= control
            case "alt", "option": f |= option
            case "cmd", "command": f |= command
            default: break
            }
        }
        return f
    }
}

public enum EventPlanner {
    public static let scrollPxPerLine = 40
    /// Maximum screenshot distance between two mouse-drag samples.
    public static let dragStepPx = 10.0
    public static let typeChunk = 20

    /// Translate one action into OS events. Element and text targets must be
    /// resolved to points before planning. `hoverMS` / `holdMS` insert a pause
    /// between moving, pressing and releasing the mouse button.
    public static func plan(_ action: Action, mapping: Mapping, held: inout HeldState,
                            hoverMS: Int = 0, holdMS: Int = 0) -> [OSEvent]
    {
        let f = held.flags
        func global(_ p: Point) -> (Double, Double) {
            mapping.toGlobal(Double(p.x), Double(p.y))
        }

        switch action.verb {
        case .move:
            guard case .point(let p)? = action.target else { return [] }
            let g = global(p)
            if let b = held.button {
                return [OSEvent(.mouseDrag, x: g.0, y: g.1, button: b, flags: f)]
            }
            return [OSEvent(.mouseMove, x: g.0, y: g.1, flags: f)]

        case .click, .double, .right:
            guard case .point(let p)? = action.target else { return [] }
            let g = global(p)
            let button: MouseButton = action.button ?? .left
            let count = action.verb == .double ? 2 : (action.verb == .right ? 1 : (action.count ?? 1))
            var evs = [OSEvent(.mouseMove, x: g.0, y: g.1, flags: f)]
            if hoverMS > 0 { evs.append(OSEvent(.sleep, ms: hoverMS)) }
            for n in 1...max(1, count) {
                evs.append(OSEvent(.mouseDown, x: g.0, y: g.1, button: button, clickState: n, flags: f))
                if holdMS > 0 { evs.append(OSEvent(.sleep, ms: holdMS)) }
                evs.append(OSEvent(.mouseUp, x: g.0, y: g.1, button: button, clickState: n, flags: f))
            }
            return evs

        case .drag:
            guard case .point(let a)? = action.target, let b = action.to else { return [] }
            let pts = [a] + action.via + [b]
            let gpts = pts.map { global($0) }
            var evs = [
                OSEvent(.mouseMove, x: gpts[0].0, y: gpts[0].1, flags: f),
                OSEvent(.mouseDown, x: gpts[0].0, y: gpts[0].1, flags: f),
                OSEvent(.sleep, ms: 50),
            ]
            for i in 1..<pts.count {
                let dx = Double(pts[i].x - pts[i - 1].x)
                let dy = Double(pts[i].y - pts[i - 1].y)
                let dist = (dx * dx + dy * dy).squareRoot()
                guard dist > 0 else { continue }
                let steps = max(1, Int((dist / dragStepPx).rounded(.up)))
                let p0 = gpts[i - 1]
                let p1 = gpts[i]
                for s in 1...steps {
                    let t = Double(s) / Double(steps)
                    evs.append(OSEvent(.mouseDrag, x: p0.0 + (p1.0 - p0.0) * t, y: p0.1 + (p1.1 - p0.1) * t, flags: f))
                    evs.append(OSEvent(.sleep, ms: 12))
                }
            }
            let end = gpts[gpts.count - 1]
            evs.append(OSEvent(.mouseUp, x: end.0, y: end.1, flags: f))
            return evs

        case .scroll:
            guard case .point(let p)? = action.target else { return [] }
            let g = global(p)
            let dy = action.dy ?? 0
            func lines(_ d: Int) -> Int {
                guard d != 0 else { return 0 }
                let l = -Int((Double(d) / Double(scrollPxPerLine)).rounded())
                return l != 0 ? l : (d > 0 ? -1 : 1)
            }
            return [OSEvent(.mouseMove, x: g.0, y: g.1, flags: f),
                    OSEvent(.scroll, x: g.0, y: g.1, flags: f, dy: lines(dy))]

        case .type:
            guard let text = action.text else { return [] }
            var evs: [OSEvent] = []
            var chunk = ""
            var units = 0
            for ch in text {
                let u = ch.utf16.count
                if units + u > typeChunk {
                    evs.append(OSEvent(.unicode, flags: f, text: chunk))
                    chunk = ""
                    units = 0
                }
                chunk.append(ch)
                units += u
            }
            if !chunk.isEmpty { evs.append(OSEvent(.unicode, flags: f, text: chunk)) }
            return evs

        case .press:
            guard let keys = action.keys, !keys.isEmpty else { return [] }
            let mods = keys.filter(KeyFlags.isModifier)
            let mains = keys.filter { !KeyFlags.isModifier($0) }
            let all = f | KeyFlags.flags(for: mods)
            var evs: [OSEvent] = []
            var acc = f
            for m in mods {
                acc |= KeyFlags.flags(for: [m])
                evs.append(OSEvent(.keyDown, key: m, flags: acc))
            }
            for k in mains {
                evs.append(OSEvent(.keyDown, key: k, flags: all))
                evs.append(OSEvent(.keyUp, key: k, flags: all))
            }
            for m in mods.reversed() {
                acc &= ~KeyFlags.flags(for: [m]) | f
                evs.append(OSEvent(.keyUp, key: m, flags: acc))
            }
            return evs

        case .append:
            guard let text = action.text, !text.isEmpty else { return [] }
            // Move the caret to the end before inserting so existing content survives.
            var evs = plan(Action(verb: .press, keys: ["cmd", "down"]), mapping: mapping, held: &held)
            evs.append(contentsOf: plan(Action(verb: .type, text: text), mapping: mapping, held: &held))
            return evs

        case .wait:
            return [OSEvent(.sleep, ms: action.ms ?? 0)]

        case .select, .focus, .open, .say, .done, .fail, .point:
            return []
        }
    }

    /// Release everything held: mouse button first, then keys in reverse press order.
    public static func releaseAll(_ held: inout HeldState) -> [OSEvent] {
        var evs: [OSEvent] = []
        if let b = held.button {
            evs.append(OSEvent(.mouseUp, button: b))
            held.button = nil
        }
        while let k = held.keys.popLast() {
            evs.append(OSEvent(.keyUp, key: k, flags: held.flags))
        }
        return evs
    }
}
