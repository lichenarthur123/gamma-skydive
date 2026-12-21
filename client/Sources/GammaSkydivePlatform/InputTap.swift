import ApplicationServices
import CoreGraphics
import Foundation
import GammaSkydiveCore

/// Listen-only CGEventTap: tells the session when the user takes over.
/// It never modifies or blocks events.
public final class UserInputTap {
    public var onInterrupt: (() -> Void)?
    public var onKill: (() -> Void)?
    public var onEscape: (() -> Void)?
    public var agentBusy: () -> Bool = { false }
    /// Events originating from the shell's own UI or control hotkeys return true here.
    public var shouldIgnore: ((ObservedInput) -> Bool)?
    public private(set) var error: String?

    public static let mask: CGEventMask = {
        let types: [CGEventType] = [.keyDown, .keyUp, .flagsChanged, .leftMouseDown, .rightMouseDown,
                                    .otherMouseDown, .leftMouseUp, .mouseMoved, .leftMouseDragged,
                                    .rightMouseDragged, .scrollWheel]
        return types.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
    }()

    private let clock: SessionClock
    private var arbiter: InputArbiter
    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    public init(clock: SessionClock, tolerance: String = "standard") {
        self.clock = clock
        arbiter = InputArbiter(eventTag: Skydive.eventTag)
        arbiter.apply(tolerance: tolerance)
    }

    public static func observe(_ type: CGEventType, _ event: CGEvent, time: Double) -> ObservedInput? {
        let kind: ObservedInput.Kind
        switch type {
        case .keyDown: kind = .keyDown
        case .keyUp: kind = .keyUp
        case .flagsChanged: kind = .flagsChanged
        case .leftMouseDown, .rightMouseDown, .otherMouseDown: kind = .mouseDown
        case .leftMouseUp, .rightMouseUp: kind = .mouseUp
        case .mouseMoved: kind = .mouseMove
        case .leftMouseDragged, .rightMouseDragged: kind = .mouseDrag
        case .scrollWheel: kind = .scroll
        default: return nil
        }
        let isKey = kind == .keyDown || kind == .keyUp || kind == .flagsChanged
        let code = (kind == .keyDown || kind == .keyUp)
            ? UInt16(event.getIntegerValueField(.keyboardEventKeycode)) : nil
        let p = isKey ? nil : Optional(event.location)
        return ObservedInput(
            kind: kind,
            keyCode: code,
            userData: event.getIntegerValueField(.eventSourceUserData),
            time: time,
            x: p.map { Double($0.x) },
            y: p.map { Double($0.y) },
            modifiers: isKey ? event.flags.rawValue : 0
        )
    }

    @discardableResult
    public func handle(_ input: ObservedInput) -> InputArbiter.Decision {
        if shouldIgnore?(input) == true { return .ignore }
        let wasBusy = agentBusy()
        if input.kind == .keyDown, input.keyCode == 53, input.userData != Skydive.eventTag {
            onEscape?()
        }
        let decision = arbiter.observe(input, agentBusy: wasBusy)
        switch decision {
        case .interrupt: onInterrupt?()
        case .killAll: onKill?()
        case .ignore: break
        }
        return decision
    }

    public func resetKillSwitch() {
        arbiter.killSwitch.reset()
    }

    @discardableResult
    public func start() -> Bool {
        let ref = Unmanaged.passUnretained(self).toOpaque()
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let me = Unmanaged<UserInputTap>.fromOpaque(refcon).takeUnretainedValue()
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                if let tap = me.tap { CGEvent.tapEnable(tap: tap, enable: true) }
            } else if let observed = UserInputTap.observe(type, event, time: me.clock.now()) {
                me.handle(observed)
            }
            return Unmanaged.passUnretained(event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: Self.mask,
            callback: callback,
            userInfo: ref
        ) else {
            error = "cannot create the input tap (grant Accessibility or Input Monitoring)"
            return false
        }
        self.tap = tap
        let source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    public func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let runLoopSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes) }
        tap = nil
        runLoopSource = nil
    }
}
