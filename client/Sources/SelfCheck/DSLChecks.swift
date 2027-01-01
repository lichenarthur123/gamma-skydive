import Foundation
import GammaSkydiveCore

private func parse(_ line: String) -> Action? {
    switch LineParser.parse(line) {
    case .success(let a): return a
    case .failure: return nil
    }
}

private func parseError(_ line: String) -> ParseError? {
    switch LineParser.parse(line) {
    case .success: return nil
    case .failure(let e): return e
    }
}

func dslChecks() {
    let caps = Set(Verb.allCases)

    let click = parse("click #7")
    check.expectEqual(click?.verb, Verb.click, "click verb")
    check.expectEqual(click?.target, Target.element(7), "click target")
    check.expectEqual(click?.button, MouseButton.left, "click button")
    check.expectEqual(click?.count, 1, "click count")

    check.expectEqual(parse("act click #7")?.target, Target.element(7), "act prefix")
    check.expectEqual(parse("`click #7`")?.target, Target.element(7), "backticks")

    let full = parse("act click 640 360 right 2")
    check.expectEqual(full?.target, Target.point(Point(640, 360)), "point target")
    check.expectEqual(full?.button, MouseButton.right, "point button")
    check.expectEqual(full?.count, 2, "point count")

    check.expectEqual(parse("double #3")?.verb, Verb.double, "double verb")
    check.expectEqual(parse("double #3")?.count, 2, "double count")
    check.expectEqual(parse("right #3")?.button, MouseButton.right, "right button")

    check.expectEqual(parse("move 10 20")?.target, Target.point(Point(10, 20)), "move")
    check.expectEqual(parse("focus #5")?.verb, Verb.focus, "focus")
    check.expectEqual(parse("point #5 \"登录按钮\"")?.label, "登录按钮", "point label")

    let drag = parse("drag 100 200 400 500")
    check.expectEqual(drag?.target, Target.point(Point(100, 200)), "drag from")
    check.expectEqual(drag?.to, Point(400, 500), "drag to")
    check.expectEqual(drag?.via, [], "straight drag has no waypoints")

    let curve = parse("drag 100 200 150 150 250 150 300 200")
    check.expectEqual(curve?.target, Target.point(Point(100, 200)), "curve drag from")
    check.expectEqual(curve?.via, [Point(150, 150), Point(250, 150)], "curve drag waypoints")
    check.expectEqual(curve?.to, Point(300, 200), "curve drag to")
    check.expectEqual(curve?.line, "drag 100 200 150 150 250 150 300 200", "curve drag line")
    check.expect(parse("drag 1 2 3 4 5") == nil, "odd drag")
    check.expect(parse("drag 1 2 3 4 " + String(repeating: "1 1 ", count: 31)) == nil, "drag over 32 points")
    check.expect(parse("drag 1 2 3 4 " + String(repeating: "1 1 ", count: 30)) != nil, "drag at 32 points")

    check.expectEqual(parse("scroll #5 dy -300")?.dy, -300, "scroll element")
    check.expectEqual(parse("scroll 640 360 240")?.dy, 240, "scroll point")

    let plain = parse("type \"会议改到周五 10 点\"")
    check.expectEqual(plain?.text, "会议改到周五 10 点", "type text")
    check.expectNil(plain?.target, "type no target")
    let targeted = parse("type #7 \"42\"")
    check.expectEqual(targeted?.target, Target.element(7), "type element")
    check.expectEqual(targeted?.text, "42", "type element text")

    let select = parse("select #7 \"每周\"")
    check.expectEqual(select?.verb, Verb.select, "select verb")
    check.expectEqual(select?.target, Target.element(7), "select element")
    check.expectEqual(select?.text, "每周", "select option")
    check.expectEqual(select?.line, "select #7 \"每周\"", "select line")

    let append = parse("append #7 \"（补记）\"")
    check.expectEqual(append?.verb, Verb.append, "append verb")
    check.expectEqual(append?.target, Target.element(7), "append element")
    check.expectEqual(append?.text, "（补记）", "append text")
    let appendPlain = parse("append \"more\"")
    check.expectNil(appendPlain?.target, "append without target")
    check.expectEqual(appendPlain?.text, "more", "append focused text")
    check.expect(parse("select 10 20 \"x\"") == nil, "select rejects points")
    check.expect(parse("append hello") == nil, "unquoted append")
    check.expect(parse("append #7") == nil, "append without text")

    check.expect(parse("open Safari")?.endsStep == true, "open ends step")
    check.expect(parse("wait 500")?.endsStep == true, "wait ends step")
    check.expect(parse("press return")?.endsStep == true, "return ends step")
    check.expect(parse("press cmd+s")?.endsStep == false, "chord does not end step")
    check.expect(parse("click #1")?.changesScreen == true, "click changes screen")
    check.expect(parse("point #1")?.changesScreen == false, "point does not change screen")

    check.expectEqual(parse("type \"say \\\"hi\\\"\"")?.text, "say \"hi\"", "escaped quotes")
    check.expectEqual(parse("say \"line\\nbreak\"")?.text, "line\nbreak", "escaped newline")

    check.expectEqual(parse("press cmd+shift+4")?.keys, ["cmd", "shift", "4"], "chord")

    check.expectEqual(parse("open Safari")?.text, "Safari", "open word")
    check.expectEqual(parse("open \"Google Chrome\"")?.text, "Google Chrome", "open string")
    check.expectEqual(parse("wait 500")?.ms, 500, "wait")
    check.expectEqual(parse("done \"已完成\"")?.verb, Verb.done, "done")
    check.expectEqual(parse("fail \"窗口没找到\"")?.verb, Verb.fail, "fail")

    check.expectEqual(parseError("teleport #1"), ParseError.unknownVerb("teleport"), "unknown verb")
    check.expect(parse("click") == nil, "click without target")
    check.expect(parse("drag 1 2 3") == nil, "short drag")
    check.expect(parse("type hello") == nil, "unquoted type")
    check.expect(parse("focus 10 20") == nil, "focus point")
    check.expectEqual(parseError("type \"oops"), ParseError.unterminatedString, "unterminated")

    check.expect(parse("type \"hello\" and press enter") == nil,
                 "compound line stays invalid for parse")
    check.expectEqual(LineParser.splitCompound("type \"hello\" and press enter"),
                      ["type \"hello\"", "press enter"], "compound split type and press enter")
    check.expectEqual(LineParser.splitCompound("type \"a and b\" and press enter"),
                      ["type \"a and b\"", "press enter"], "compound split ignores and inside quotes")
    check.expectEqual(LineParser.splitCompound("type \"say \\\"and\\\" ok\" and press enter"),
                      ["type \"say \\\"and\\\" ok\"", "press enter"],
                      "compound split respects escaped quotes")
    check.expectEqual(LineParser.splitCompound("click #7 THEN type \"x\""),
                      ["click #7", "type \"x\""], "compound split is case-insensitive")
    check.expectEqual(LineParser.splitCompound("`act type \"x\" and press cmd+s`"),
                      ["type \"x\"", "press cmd+s"], "compound split normalizes wrappers")
    check.expectNil(LineParser.splitCompound("type \"hello\""), "single action is not compound")
    check.expectNil(LineParser.splitCompound("type \"hello\" and dance"),
                    "compound with invalid clause stays unsplit")
    check.expectNil(LineParser.splitCompound("type \"hello\" and"),
                    "trailing connector stays unsplit")
    check.expectNil(LineParser.splitCompound("click #1 or press enter"),
                    "unsupported connector stays unsplit")

    let inBounds = Action(verb: .click, target: Target.point(Point(10, 10)))
    check.expect(LineParser.validate(inBounds, caps: caps, imageWidth: 1280, imageHeight: 831).isSuccess,
                 "in bounds rejected")

    let outOfBounds = Action(verb: .click, target: Target.point(Point(1280, 10)))
    if case .failure(.pointOutOfBounds) = LineParser.validate(outOfBounds, caps: caps,
                                                             imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "out of bounds accepted")
    }

    let badVia = Action(verb: .drag, target: Target.point(Point(10, 10)),
                        to: Point(20, 20), via: [Point(2000, 10)])
    if case .failure(.pointOutOfBounds) = LineParser.validate(badVia, caps: caps,
                                                              imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "via out of bounds accepted")
    }

    let uncapped = Action(verb: .click, target: Target.element(1))
    if case .failure(.verbNotInCaps) = LineParser.validate(uncapped, caps: [.type],
                                                          imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "uncapped verb accepted")
    }

    let badKey = Action(verb: .press, keys: ["cmd", "hyper"])
    if case .failure(.unknownKey("hyper")) = LineParser.validate(badKey, caps: caps,
                                                                imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "unknown key accepted")
    }

    let enter = LineParser.parse("press enter")
    check.expectEqual(try? enter.get().keys, ["enter"], "enter alias parses")
    check.expect(LineParser.validate(try! enter.get(), caps: caps,
                                     imageWidth: 1280, imageHeight: 831).isSuccess,
                 "enter accepted")

    let esc = LineParser.parse("press esc")
    check.expectEqual(try? esc.get().keys, ["esc"], "esc alias parses")
    check.expect(LineParser.validate(try! esc.get(), caps: caps,
                                     imageWidth: 1280, imageHeight: 831).isSuccess,
                 "esc accepted")

    let badCount = Action(verb: .click, target: Target.element(1), count: 4)
    if case .failure(.badCount) = LineParser.validate(badCount, caps: caps,
                                                     imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "count 4 accepted")
    }

    let pointSelect = Action(verb: .select, target: Target.point(Point(1, 1)), text: "x")
    if case .failure(.badArguments) = LineParser.validate(pointSelect, caps: caps,
                                                         imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "point select accepted")
    }

    let emptyAppend = Action(verb: .append, text: "")
    if case .failure(.badArguments) = LineParser.validate(emptyAppend, caps: caps,
                                                         imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "empty append accepted")
    }

    let url = Action(verb: .open, text: "https://example.com")
    if case .failure(.badOpenTarget) = LineParser.validate(url, caps: caps,
                                                          imageWidth: 1280, imageHeight: 831) {
        check.expect(true, "")
    } else {
        check.expect(false, "URL open accepted")
    }
}

private extension Result {
    var isSuccess: Bool {
        if case .success = self { return true }
        return false
    }
}
