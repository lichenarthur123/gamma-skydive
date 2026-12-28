import Foundation
import GammaSkydiveCore

func eventPlanChecks() {
    let display = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 1280, heightPt: 800, scale: 1)
    let mapping = Mapping(shotW: 1280, shotH: 800, display: display)

    func plan(_ a: Action, _ held: inout HeldState) -> [OSEvent] {
        EventPlanner.plan(a, mapping: mapping, held: &held)
    }

    var held = HeldState()
    let click = plan(Action(verb: .click, target: Target.point(Point(100, 200)), count: 1), &held)
    check.expectEqual(click.map(\.kind), [.mouseMove, .mouseDown, .mouseUp], "click kinds")
    check.expectEqual(click[1].x, 100.5, "click x")
    check.expectEqual(click[1].y, 200.5, "click y")
    check.expectEqual(click[1].clickState, 1, "click state")

    var heldDouble = HeldState()
    let double = plan(Action(verb: .double, target: Target.point(Point(10, 10)), count: 2), &heldDouble)
    check.expectEqual(double.filter { $0.kind == .mouseDown }.map(\.clickState), [1, 2], "double states")
    check.expectEqual(double.count, 5, "double events")

    var heldDrag = HeldState()
    let drag = plan(Action(verb: .drag, target: Target.point(Point(0, 0)), to: Point(80, 0)), &heldDrag)
    let drags = drag.filter { $0.kind == .mouseDrag }
    check.expectEqual(drags.count, 8, "drag steps")
    check.expectEqual(drags.first?.x, 10.5, "drag first")
    check.expectEqual(drags.last?.x, 80.5, "drag last")
    check.expectEqual(drag.last?.kind, OSEvent.Kind.mouseUp, "drag release")

    var heldCurve = HeldState()
    let curve = plan(Action(verb: .drag, target: Target.point(Point(0, 0)),
                            to: Point(80, 0), via: [Point(40, 40)]), &heldCurve)
    let curveDrags = curve.filter { $0.kind == .mouseDrag }
    check.expectEqual(curveDrags.count, 12, "curve drag steps")
    check.expectEqual(curveDrags[5].x, 40.5, "curve waypoint x")
    check.expectEqual(curveDrags[5].y, 40.5, "curve waypoint y")
    check.expectEqual(curveDrags.last?.x, 80.5, "curve end x")
    check.expectEqual(curveDrags.last?.y, 0.5, "curve end y")
    check.expectEqual(curve.filter { $0.kind == .mouseDown }.count, 1, "curve single press")
    check.expectEqual(curve.filter { $0.kind == .mouseUp }.count, 1, "curve single release")
    check.expectEqual(curve.first?.kind, OSEvent.Kind.mouseMove, "curve move first")

    var heldDegenerate = HeldState()
    let degenerate = plan(Action(verb: .drag, target: Target.point(Point(10, 10)),
                                 to: Point(10, 10), via: [Point(10, 10)]), &heldDegenerate)
    check.expectEqual(degenerate.filter { $0.kind == .mouseDrag }.count, 0, "zero-length drag emits no samples")
    check.expectEqual(degenerate.last?.kind, OSEvent.Kind.mouseUp, "zero-length drag still releases")

    var heldScroll = HeldState()
    let scroll = plan(Action(verb: .scroll, target: Target.point(Point(5, 5)), dy: 300), &heldScroll)
    check.expectEqual(scroll.map(\.kind), [.mouseMove, .scroll], "scroll kinds")
    check.expectEqual(scroll[1].dy, -8, "scroll lines")

    var heldSmall = HeldState()
    let small = plan(Action(verb: .scroll, target: Target.point(Point(5, 5)), dy: 5), &heldSmall)
    check.expectEqual(small[1].dy, -1, "scroll minimum")

    var heldType = HeldState()
    let typed = plan(Action(verb: .type, text: String(repeating: "a", count: 45)), &heldType)
    check.expectEqual(typed.count, 3, "type chunks")
    check.expectEqual(typed.map { $0.text?.count }, [20, 20, 5], "chunk sizes")
    check.expectEqual(typed[0].kind, OSEvent.Kind.unicode, "unicode kind")

    var heldWide = HeldState()
    let wide = plan(Action(verb: .type, text: String(repeating: "😀", count: 12)), &heldWide)
    check.expectEqual(wide.map { $0.text?.utf16.count }, [20, 4], "utf16 chunks")

    var heldPress = HeldState()
    let press = plan(Action(verb: .press, keys: ["cmd", "shift", "4"]), &heldPress)
    check.expectEqual(press.count, 6, "press count")
    check.expectEqual(press.map(\.kind),
                      [.keyDown, .keyDown, .keyDown, .keyUp, .keyUp, .keyUp], "press kinds")
    check.expectEqual(press[1].flags, KeyFlags.command | KeyFlags.shift, "press flags")
    check.expectEqual(press[4].flags, KeyFlags.command, "shift release flags")
    check.expectEqual(press[5].flags, 0, "cmd release flags")

    var heldMod = HeldState()
    heldMod.keys = ["cmd"]
    let chord = plan(Action(verb: .press, keys: ["a"]), &heldMod)
    check.expectEqual(chord.count, 2, "held modifier count")
    check.expectEqual(chord[0].flags, KeyFlags.command, "held modifier flags")

    var heldWait = HeldState()
    let wait = plan(Action(verb: .wait, ms: 250), &heldWait)
    check.expectEqual(wait.map(\.kind), [.sleep], "wait kind")
    check.expectEqual(wait[0].ms, 250, "wait ms")

    var heldNoop = HeldState()
    check.expect(plan(Action(verb: .open, text: "Safari"), &heldNoop).isEmpty, "open plans nothing")
    check.expect(plan(Action(verb: .done, text: "ok"), &heldNoop).isEmpty, "done plans nothing")
    check.expect(plan(Action(verb: .focus, target: Target.element(1)), &heldNoop).isEmpty, "focus plans nothing")
    check.expect(plan(Action(verb: .select, target: Target.element(1), text: "x"), &heldNoop).isEmpty,
                 "select plans nothing")

    var heldAppend = HeldState()
    let append = plan(Action(verb: .append, text: "tail"), &heldAppend)
    check.expectEqual(append.map(\.kind), [.keyDown, .keyDown, .keyUp, .keyUp, .unicode], "append kinds")
    check.expectEqual(append[0].key, "cmd", "append holds cmd")
    check.expectEqual(append[1].key, "down", "append moves the caret")
    check.expectEqual(append[1].flags, KeyFlags.command, "append caret flags")
    check.expectEqual(append[4].text, "tail", "append text")

    var heldDwell = HeldState()
    let dwell = EventPlanner.plan(Action(verb: .click, target: Target.point(Point(1, 1))),
                                  mapping: mapping, held: &heldDwell, hoverMS: 80, holdMS: 40)
    check.expectEqual(dwell.map(\.kind), [.mouseMove, .sleep, .mouseDown, .sleep, .mouseUp],
                      "click dwell kinds")
    check.expectEqual(dwell[1].ms, 80, "hover ms")
    check.expectEqual(dwell[3].ms, 40, "hold ms")

    var heldRelease = HeldState()
    heldRelease.keys = ["cmd", "shift"]
    heldRelease.button = .left
    let release = EventPlanner.releaseAll(&heldRelease)
    check.expectEqual(release.map(\.kind), [.mouseUp, .keyUp, .keyUp], "release order")
    check.expectEqual(release[1].key, "shift", "release first key")
    check.expectEqual(release[2].key, "cmd", "release second key")
    check.expect(heldRelease.isEmpty, "held not cleared")

    var heldRight = HeldState()
    heldRight.button = .right
    let right = EventPlanner.releaseAll(&heldRight)
    check.expectEqual(right.first?.button, MouseButton.right, "right release")
    check.expectNil(heldRight.button, "button cleared")
}
