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

    let arenaJSON = #"""
    {"name":"client-arenabench","cases":[{"name":"textedit-hello",
    "task":"在 TextEdit 输入 hello","app":"TextEdit","maxSteps":12,
    "expect":{"outcome":"done","reasonContains":"hello"}}]}
    """#
    if let arena = try? JSONDecoder().decode(ArenaBenchManifest.self, from: Data(arenaJSON.utf8)) {
        check.expectEqual(arena.name, "client-arenabench", "arena manifest name")
        check.expectEqual(arena.cases.count, 1, "arena manifest case count")
        check.expectEqual(arena.cases.first?.app, "TextEdit", "arena case app")
        check.expectEqual(arena.cases.first?.maxSteps, 12, "arena case max steps")
        check.expectEqual(arena.cases.first?.expect.reasonContains, "hello", "arena expect reason")
    } else {
        check.expect(false, "arena manifest decode")
    }

    check.expect(ArenaBenchScorer.score(outcome: "done", reason: "已输入 hello",
                                       expectation: ArenaBenchExpectation(outcome: "done", reasonContains: "hello")).pass,
                 "arena outcome and reason match")
    check.expect(!ArenaBenchScorer.score(outcome: "failed", reason: "x",
                                        expectation: ArenaBenchExpectation(outcome: "done")).pass,
                 "arena outcome mismatch")
    check.expect(!ArenaBenchScorer.score(outcome: "done", reason: "已输入 hi",
                                        expectation: ArenaBenchExpectation(outcome: "done", reasonContains: "hello")).pass,
                 "arena reason mismatch")

    let arenaReport = ArenaBenchReport(manifest: "m", mode: "dry_run", runs: 1, passed: 1, total: 1,
                                     results: [ArenaBenchRunResult(scenario: "c", run: 1, pass: true,
                                                                  outcome: "done", steps: 2,
                                                                  reason: "ok", elapsedMS: 10)])
    let encoded = String(data: try! JSONEncoder().encode(arenaReport), encoding: .utf8) ?? ""
    check.expect(encoded.contains("\"case\""), "arena report encodes case key")
    check.expect(encoded.contains("\"falseDone\""), "arena report encodes false done")

    let verifyJSON = #"""
    {"name":"verify","cases":[{"name":"file","task":"t",
    "setup":["true"],"teardown":["true"],
    "verify":{"command":"test -f /tmp/x","timeoutMs":5000},"expect":{}}]}
    """#
    if let m = try? JSONDecoder().decode(ArenaBenchManifest.self, from: Data(verifyJSON.utf8)) {
        check.expectEqual(m.cases.first?.verify?.command, "test -f /tmp/x", "arena verify command")
        check.expectEqual(m.cases.first?.verify?.timeoutMs, 5000, "arena verify timeout")
        check.expectEqual(m.cases.first?.setup?.count, 1, "arena setup count")
        check.expectEqual(m.cases.first?.teardown?.count, 1, "arena teardown count")
        check.expectEqual(m.cases.first?.expect.outcome, nil, "arena outcome optional")
        check.expect((try? ArenaBenchManifest.validate(m)) != nil, "verify-only manifest validates")
    } else {
        check.expect(false, "verify manifest decode")
    }

    check.expect((try? ArenaBenchManifest.validate(ArenaBenchManifest(name: "x", cases: [
        ArenaBenchCase(name: "c", task: "t"),
    ]))) == nil, "case needs outcome or verify")

    check.expect((try? ArenaBenchManifest.validate(ArenaBenchManifest(name: "x", cases: [
        ArenaBenchCase(name: "c", task: "t", expect: ArenaBenchExpectation(outcome: "nope")),
    ]))) == nil, "unknown outcome rejected")

    check.expect((try? ArenaBenchManifest.validate(ArenaBenchManifest(name: "x", cases: [
        ArenaBenchCase(name: "c", task: "t", verify: ArenaBenchVerify(command: " ")),
    ]))) == nil, "empty verify command rejected")

    check.expect(ArenaBenchScorer.score(outcome: "done", reason: "x",
                                       expectation: ArenaBenchExpectation(), verified: true).pass,
                 "verified pass without outcome")
    check.expect(!ArenaBenchScorer.score(outcome: "done", reason: "x",
                                        expectation: ArenaBenchExpectation(), verified: false).pass,
                 "verified fail")
    check.expect(!ArenaBenchScorer.score(outcome: "failed", reason: "x",
                                        expectation: ArenaBenchExpectation(outcome: "done"),
                                        verified: true).pass,
                 "outcome constraint applies with verify")
    check.expect(!ArenaBenchScorer.score(outcome: "done", reason: "x",
                                        expectation: ArenaBenchExpectation()).pass,
                 "no expectation fails")
    check.expect(ArenaBenchRunResult(scenario: "c", run: 1, pass: false, outcome: "done",
                                    steps: 1, reason: "verify failed", elapsedMS: 1,
                                    verified: false, falseDone: true).falseDone,
                 "false done flag")

    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let manifestPath = repoRoot.appendingPathComponent("bench/arenabench/manifest.json").path
    if let manifest = try? ArenaBenchManifest.load(path: manifestPath) {
        check.expectEqual(manifest.name, "client-arenabench", "arenabench manifest name")
        check.expectEqual(manifest.cases.count, 21, "arenabench manifest case count")
    } else {
        check.expect(false, "arenabench manifest loads")
    }
}
