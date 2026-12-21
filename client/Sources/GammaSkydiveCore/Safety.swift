import Foundation

public enum Decision: Equatable, Sendable {
    case allow
    case confirm(String)
    case deny(String)
}

public struct GateContext: Sendable {
    public var caps: Set<Verb>
    public var imageWidth: Int
    public var imageHeight: Int
    public var actionsThisStep: Int
    public var maxActionsPerStep: Int
    public var secureNumbers: Set<Int>
    public var knownApps: Set<String>
    public var clicksLastSecond: Int
    public var maxClicksPerSecond: Int
    public var confirmOverrides: [String: Bool]

    public init(caps: Set<Verb>, imageWidth: Int, imageHeight: Int, actionsThisStep: Int = 0,
                maxActionsPerStep: Int = 3, secureNumbers: Set<Int> = [], knownApps: Set<String> = [],
                clicksLastSecond: Int = 0, maxClicksPerSecond: Int = 4,
                confirmOverrides: [String: Bool] = [:])
    {
        self.caps = caps
        self.imageWidth = imageWidth
        self.imageHeight = imageHeight
        self.actionsThisStep = actionsThisStep
        self.maxActionsPerStep = maxActionsPerStep
        self.secureNumbers = secureNumbers
        self.knownApps = knownApps
        self.clicksLastSecond = clicksLastSecond
        self.maxClicksPerSecond = maxClicksPerSecond
        self.confirmOverrides = confirmOverrides
    }
}

public enum SafetyGate {
    public static let dangerousFragments: [String] = [
        "rm -rf", "sudo ", "| sh", "| bash", "> /etc", "mkfs", "dd if=", "chmod 777",
        ":(){", "curl ", "wget ",
    ]

    public static let sensitiveWords: [String] = [
        "发送", "删除", "支付", "购买", "转账", "密码", "安装", "授权",
        "send", "delete", "pay", "purchase", "password", "install", "allow",
    ]

    public static func check(_ action: Action, _ ctx: GateContext) -> Decision {
        func overridden(_ rule: String, _ fallback: Decision) -> Decision {
            guard let v = ctx.confirmOverrides[rule] else { return fallback }
            return v ? fallback : .allow
        }

        guard ctx.caps.contains(action.verb) else {
            return .deny("verb_not_in_caps")
        }

        if let n = action.elementNumber, ctx.secureNumbers.contains(n) {
            return .deny("secure_target")
        }

        if let text = action.text, action.verb == .type || action.verb == .say || action.verb == .done {
            let lower = text.lowercased()
            if dangerousFragments.contains(where: { lower.contains($0) }) {
                return .deny("unsafe_text")
            }
        }

        if action.verb == .click || action.verb == .double || action.verb == .right {
            if ctx.clicksLastSecond >= ctx.maxClicksPerSecond {
                return .deny("click_rate")
            }
        }

        if action.verb == .drag {
            return overridden("drag", .confirm("拖拽会改变界面状态，确认执行"))
        }

        if ctx.actionsThisStep >= ctx.maxActionsPerStep {
            return overridden("batch", .confirm("本步动作数已达上限，确认继续"))
        }

        if action.verb == .open, let name = action.text {
            let key = name.lowercased()
            if !ctx.knownApps.contains(key) {
                return overridden("unknown_app", .confirm("打开未知应用「\(name)」"))
            }
        }

        if let text = action.text, action.verb == .type {
            let lower = text.lowercased()
            if sensitiveWords.contains(where: { lower.contains($0) }) {
                return overridden("sensitive_text", .confirm("输入内容可能触发敏感操作"))
            }
        }

        return .allow
    }
}

/// What the listen-only tap saw, reduced to what the arbiter needs.
public struct ObservedInput: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case keyDown, keyUp, flagsChanged, mouseDown, mouseUp, mouseMove, mouseDrag, scroll
    }

    public var kind: Kind
    public var keyCode: UInt16?
    public var userData: Int64
    public var time: Double
    public var x: Double?
    public var y: Double?
    public var modifiers: UInt64

    public init(kind: Kind, keyCode: UInt16? = nil, userData: Int64 = 0, time: Double,
                x: Double? = nil, y: Double? = nil, modifiers: UInt64 = 0)
    {
        self.kind = kind
        self.keyCode = keyCode
        self.userData = userData
        self.time = time
        self.x = x
        self.y = y
        self.modifiers = modifiers
    }
}

/// Esc twice within `window` seconds stops everything. Pure.
public struct KillSwitch: Sendable {
    public var window: Double
    public private(set) var lastEscape: Double?
    public private(set) var reason: String?
    public var stopped: Bool { reason != nil }

    public init(window: Double = 1.0) {
        self.window = window
    }

    public mutating func onEscape(at t: Double) -> Bool {
        if let last = lastEscape, t - last >= 0, t - last <= window {
            trigger("Esc pressed twice")
            lastEscape = nil
            return true
        }
        lastEscape = t
        return false
    }

    public mutating func trigger(_ why: String) {
        if reason == nil { reason = why }
    }

    public mutating func reset() {
        reason = nil
        lastEscape = nil
    }
}

/// User priority rules. Pure.
public struct InputArbiter: Sendable {
    public enum Decision: Equatable, Sendable {
        case ignore, interrupt, killAll
    }

    public var killSwitch = KillSwitch()
    public var moveThreshold = 3
    public var moveWindow = 0.25
    public var minTravel = 0.0
    public var eventTag: Int64
    public private(set) var lastUserInput: Double?
    private var moves: [(time: Double, x: Double?, y: Double?)] = []

    public init(eventTag: Int64) {
        self.eventTag = eventTag
    }

    public mutating func observe(_ e: ObservedInput, agentBusy: Bool) -> Decision {
        if e.userData == eventTag { return .ignore }
        if e.kind == .keyDown, e.keyCode == 53 {
            lastUserInput = e.time
            if killSwitch.onEscape(at: e.time) { return .killAll }
            return agentBusy ? .interrupt : .ignore
        }
        lastUserInput = e.time
        guard agentBusy else { return .ignore }
        switch e.kind {
        case .keyDown, .mouseDown, .scroll, .mouseDrag, .flagsChanged:
            return .interrupt
        case .mouseMove:
            moves = moves.filter { e.time - $0.time <= moveWindow } + [(e.time, e.x, e.y)]
            guard moves.count >= moveThreshold else { return .ignore }
            guard minTravel > 0, let a = moves.first, let ax = a.x, let ay = a.y,
                  let bx = e.x, let by = e.y
            else {
                return .interrupt
            }
            return hypot(bx - ax, by - ay) >= minTravel ? .interrupt : .ignore
        case .keyUp, .mouseUp:
            return .ignore
        }
    }

    public func idleFor(now: Double) -> Double {
        lastUserInput.map { now - $0 } ?? .infinity
    }

    public mutating func apply(tolerance: String) {
        switch tolerance {
        case "sensitive":
            moveThreshold = 2
            moveWindow = 0.25
            minTravel = 0
        case "assistive":
            moveThreshold = 3
            moveWindow = 0.5
            minTravel = 48
        default:
            moveThreshold = 3
            moveWindow = 0.25
            minTravel = 0
        }
        moves.removeAll()
    }
}
