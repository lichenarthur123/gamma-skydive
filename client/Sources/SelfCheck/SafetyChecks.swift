import Foundation
import GammaSkydiveCore

func safetyChecks() {
    let all = Set(Verb.allCases)

    func ctx(_ f: (inout GateContext) -> Void = { _ in }) -> GateContext {
        var c = GateContext(caps: all, imageWidth: 1280, imageHeight: 831)
        f(&c)
        return c
    }

    let plainClick = Action(verb: .click, target: Target.element(1), count: 1)
    check.expectEqual(SafetyGate.check(plainClick, ctx()), Decision.allow, "plain click")

    let drag = Action(verb: .drag, target: Target.point(Point(1, 1)), to: Point(9, 9))
    check.expectEqual(SafetyGate.check(drag, ctx { $0.caps = [.click] }), Decision.deny("verb_not_in_caps"),
                      "cap denial")
    check.expectEqual(SafetyGate.check(Action(verb: .click, target: Target.element(3)),
                                       ctx { $0.secureNumbers = [3] }),
                      Decision.deny("secure_target"), "secure denial")
    check.expectEqual(SafetyGate.check(Action(verb: .type, text: "sudo rm -rf /"), ctx()),
                      Decision.deny("unsafe_text"), "unsafe text")
    check.expectEqual(SafetyGate.check(Action(verb: .click, target: Target.element(1)),
                                       ctx { $0.clicksLastSecond = 4 }),
                      Decision.deny("click_rate"), "click rate")

    switch SafetyGate.check(drag, ctx()) {
    case .confirm: check.expect(true, "")
    default: check.expect(false, "drag not confirmed")
    }
    switch SafetyGate.check(plainClick, ctx { $0.actionsThisStep = 3 }) {
    case .confirm: check.expect(true, "")
    default: check.expect(false, "batch limit not confirmed")
    }

    let openSteam = Action(verb: .open, text: "Steam")
    switch SafetyGate.check(openSteam, ctx()) {
    case .confirm: check.expect(true, "")
    default: check.expect(false, "unknown app not confirmed")
    }
    check.expectEqual(SafetyGate.check(openSteam, ctx { $0.knownApps = ["steam"] }), Decision.allow,
                      "known app allowed")

    switch SafetyGate.check(Action(verb: .type, text: "发送给所有人"), ctx()) {
    case .confirm: check.expect(true, "")
    default: check.expect(false, "sensitive text not confirmed")
    }

    check.expectEqual(SafetyGate.check(drag, ctx { $0.confirmOverrides = ["drag": false] }), Decision.allow,
                      "override")

    var kill = KillSwitch(window: 1)
    check.expect(!kill.onEscape(at: 10), "first esc")
    check.expect(kill.onEscape(at: 10.5), "second esc")
    check.expect(kill.stopped, "kill stopped")

    var slow = KillSwitch(window: 1)
    check.expect(!slow.onEscape(at: 10), "first esc slow")
    check.expect(!slow.onEscape(at: 11.5), "late esc")
    check.expect(!slow.stopped, "late esc not stopped")

    var arbiter = InputArbiter(eventTag: 7)
    check.expectEqual(arbiter.observe(ObservedInput(kind: .keyDown, keyCode: 0, userData: 7, time: 1),
                                      agentBusy: true), InputArbiter.Decision.ignore, "own event")
    let key = ObservedInput(kind: .keyDown, keyCode: 1, time: 1)
    check.expectEqual(arbiter.observe(key, agentBusy: false), InputArbiter.Decision.ignore, "idle input")
    check.expectEqual(arbiter.observe(key, agentBusy: true), InputArbiter.Decision.interrupt, "busy input")

    var mover = InputArbiter(eventTag: 7)
    func move(_ t: Double) -> ObservedInput {
        ObservedInput(kind: .mouseMove, time: t, x: 100, y: 100)
    }
    check.expectEqual(mover.observe(move(0), agentBusy: true), InputArbiter.Decision.ignore, "move 1")
    check.expectEqual(mover.observe(move(0.05), agentBusy: true), InputArbiter.Decision.ignore, "move 2")
    check.expectEqual(mover.observe(move(0.1), agentBusy: true), InputArbiter.Decision.interrupt, "move 3")

    var escape = InputArbiter(eventTag: 7)
    func esc(_ t: Double) -> ObservedInput {
        ObservedInput(kind: .keyDown, keyCode: 53, time: t)
    }
    check.expectEqual(escape.observe(esc(1), agentBusy: true), InputArbiter.Decision.interrupt, "esc 1")
    check.expectEqual(escape.observe(esc(1.5), agentBusy: true), InputArbiter.Decision.killAll, "esc 2")
}
