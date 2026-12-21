import Foundation
import GammaSkydiveCore

func benchChecks() {
    let json = #"""
    {"name":"smoke","cases":[{"name":"click-save","task":"save","image":"f.png",
    "elements":["#1 button @820,78"],"width":1280,"height":800,
    "expect":{"verb":"click","element":1}}]}
    """#
    if let manifest = try? JSONDecoder().decode(BenchManifest.self, from: Data(json.utf8)) {
        check.expectEqual(manifest.name, "smoke", "manifest name")
        check.expectEqual(manifest.cases.count, 1, "manifest case count")
        check.expectEqual(manifest.cases.first?.image, "f.png", "case image")
        check.expectEqual(manifest.cases.first?.expect.element, 1, "expect element")
        check.expectEqual(manifest.cases.first?.history?.count, nil, "history defaults absent")
    } else {
        check.expect(false, "manifest decode")
    }

    let table = BenchTable.build(from: ["#1 button \"保存\" @820,78", "garbage"])
    check.expectEqual(table.elements.count, 1, "table skips garbage")
    check.expectEqual(table.resolve(1)?.center, [820, 78], "table center")
    check.expectEqual(table.resolve(1)?.label, "保存", "table label")

    let click = Action(verb: .click, target: .element(1), button: .left, count: 1)
    check.expect(BenchScorer.score(click, expectation: BenchExpectation(verb: "click", element: 1),
                                   table: table).pass,
                 "element match")
    check.expect(!BenchScorer.score(click, expectation: BenchExpectation(verb: "type", element: 1),
                                    table: table).pass,
                 "verb mismatch")
    check.expect(!BenchScorer.score(click, expectation: BenchExpectation(verb: "click", element: 2),
                                    table: table).pass,
                 "element mismatch")

    let pointAction = Action(verb: .click, target: .point(Point(830, 90)), count: 1)
    check.expect(BenchScorer.score(pointAction,
                                   expectation: BenchExpectation(verb: "click", point: [820, 78], radius: 48),
                                   table: table).pass,
                 "point within radius")
    check.expect(!BenchScorer.score(pointAction,
                                    expectation: BenchExpectation(verb: "click", point: [100, 100], radius: 48),
                                    table: table).pass,
                 "point outside radius")
    check.expect(BenchScorer.score(click,
                                   expectation: BenchExpectation(verb: "click", point: [820, 78], radius: 48),
                                   table: table).pass,
                 "element center satisfies point")

    let typed = Action(verb: .type, text: "42 件")
    check.expect(BenchScorer.score(typed, expectation: BenchExpectation(verb: "type", textContains: "42"),
                                   table: table).pass,
                 "text contains")
    check.expect(!BenchScorer.score(typed, expectation: BenchExpectation(verb: "type", textContains: "43"),
                                    table: table).pass,
                 "text missing")
    check.expect(!BenchScorer.score(Action(verb: .click, target: .element(1)),
                                    expectation: BenchExpectation(verb: "click", element: 1, point: [0, 0]),
                                    table: table).pass,
                 "point expectation rejects a far element")

    check.expectEqual(BenchStats.percentile([10, 20, 30, 40], 0.5), 20, "p50")
    check.expectEqual(BenchStats.percentile([10, 20, 30, 40], 0.9), 40, "p90")
    check.expectEqual(BenchStats.percentile([], 0.5), 0, "empty percentile")

    let fullJSON = #"""
    {"name":"client-full","cases":[{"name":"textedit-hello",
    "task":"在 TextEdit 输入 hello","app":"TextEdit","maxSteps":12,
    "expect":{"outcome":"done","reasonContains":"hello"}}]}
    """#
    if let full = try? JSONDecoder().decode(FullBenchManifest.self, from: Data(fullJSON.utf8)) {
        check.expectEqual(full.name, "client-full", "full manifest name")
        check.expectEqual(full.cases.count, 1, "full manifest case count")
        check.expectEqual(full.cases.first?.app, "TextEdit", "full case app")
        check.expectEqual(full.cases.first?.maxSteps, 12, "full case max steps")
        check.expectEqual(full.cases.first?.expect.reasonContains, "hello", "full expect reason")
    } else {
        check.expect(false, "full manifest decode")
    }

    check.expect(FullBenchScorer.score(outcome: "done", reason: "已输入 hello",
                                       expectation: FullBenchExpectation(outcome: "done", reasonContains: "hello")).pass,
                 "full outcome and reason match")
    check.expect(!FullBenchScorer.score(outcome: "failed", reason: "x",
                                        expectation: FullBenchExpectation(outcome: "done")).pass,
                 "full outcome mismatch")
    check.expect(!FullBenchScorer.score(outcome: "done", reason: "已输入 hi",
                                        expectation: FullBenchExpectation(outcome: "done", reasonContains: "hello")).pass,
                 "full reason mismatch")

    let fullReport = FullBenchReport(manifest: "m", mode: "dry_run", runs: 1, passed: 1, total: 1,
                                     results: [FullBenchRunResult(scenario: "c", run: 1, pass: true,
                                                                  outcome: "done", steps: 2,
                                                                  reason: "ok", elapsedMS: 10)])
    let encoded = String(data: try! JSONEncoder().encode(fullReport), encoding: .utf8) ?? ""
    check.expect(encoded.contains("\"case\""), "full report encodes case key")
    check.expect(encoded.contains("\"falseDone\""), "full report encodes false done")

    let verifyJSON = #"""
    {"name":"verify","cases":[{"name":"file","task":"t",
    "setup":["true"],"teardown":["true"],
    "verify":{"command":"test -f /tmp/x","timeoutMs":5000},"expect":{}}]}
    """#
    if let m = try? JSONDecoder().decode(FullBenchManifest.self, from: Data(verifyJSON.utf8)) {
        check.expectEqual(m.cases.first?.verify?.command, "test -f /tmp/x", "full verify command")
        check.expectEqual(m.cases.first?.verify?.timeoutMs, 5000, "full verify timeout")
        check.expectEqual(m.cases.first?.setup?.count, 1, "full setup count")
        check.expectEqual(m.cases.first?.teardown?.count, 1, "full teardown count")
        check.expectEqual(m.cases.first?.expect.outcome, nil, "full outcome optional")
        check.expect((try? FullBenchManifest.validate(m)) != nil, "verify-only manifest validates")
    } else {
        check.expect(false, "verify manifest decode")
    }

    check.expect((try? FullBenchManifest.validate(FullBenchManifest(name: "x", cases: [
        FullBenchCase(name: "c", task: "t"),
    ]))) == nil, "case needs outcome or verify")

    check.expect((try? FullBenchManifest.validate(FullBenchManifest(name: "x", cases: [
        FullBenchCase(name: "c", task: "t", expect: FullBenchExpectation(outcome: "nope")),
    ]))) == nil, "unknown outcome rejected")

    check.expect((try? FullBenchManifest.validate(FullBenchManifest(name: "x", cases: [
        FullBenchCase(name: "c", task: "t", verify: FullBenchVerify(command: " ")),
    ]))) == nil, "empty verify command rejected")

    check.expect(FullBenchScorer.score(outcome: "done", reason: "x",
                                       expectation: FullBenchExpectation(), verified: true).pass,
                 "verified pass without outcome")
    check.expect(!FullBenchScorer.score(outcome: "done", reason: "x",
                                        expectation: FullBenchExpectation(), verified: false).pass,
                 "verified fail")
    check.expect(!FullBenchScorer.score(outcome: "failed", reason: "x",
                                        expectation: FullBenchExpectation(outcome: "done"),
                                        verified: true).pass,
                 "outcome constraint applies with verify")
    check.expect(!FullBenchScorer.score(outcome: "done", reason: "x",
                                        expectation: FullBenchExpectation()).pass,
                 "no expectation fails")
    check.expect(FullBenchRunResult(scenario: "c", run: 1, pass: false, outcome: "done",
                                    steps: 1, reason: "verify failed", elapsedMS: 1,
                                    verified: false, falseDone: true).falseDone,
                 "false done flag")
}
