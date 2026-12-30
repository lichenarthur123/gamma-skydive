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
        check.expectEqual(arena.cases.first?.eventLog, nil, "arena event_log defaults nil")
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

    let eventJSON = #"""
    {"name":"events","cases":[{"name":"ev","task":"t",
    "event_log":"~/x/result.json.log","setup":["true"],
    "expect":{"outcome":"done"}}]}
    """#
    if let m = try? JSONDecoder().decode(ArenaBenchManifest.self, from: Data(eventJSON.utf8)) {
        check.expectEqual(m.cases.first?.eventLog, "~/x/result.json.log", "arena event_log decodes")
        check.expect((try? ArenaBenchManifest.validate(m)) != nil, "event_log manifest validates")
    } else {
        check.expect(false, "event_log manifest decode")
    }
    check.expect((try? ArenaBenchManifest.validate(ArenaBenchManifest(name: "x", cases: [
        ArenaBenchCase(name: "c", task: "t", eventLog: "  ",
                       expect: ArenaBenchExpectation(outcome: "done")),
    ]))) == nil, "empty event_log rejected")
    check.expect((try? ArenaBenchManifest.validate(ArenaBenchManifest(name: "x", cases: [
        ArenaBenchCase(name: "c", task: "t", eventLog: "events.log",
                       expect: ArenaBenchExpectation(outcome: "done")),
    ]))) != nil, "event_log with path validates")

    check.expectEqual(
        BenchEvents.resolveLogPath("~/Library/Caches/a/r.log", manifestDirectory: "/m",
                                   environment: ["HOME": "/Users/tester"]),
        "/Users/tester/Library/Caches/a/r.log", "event log tilde resolves from HOME")
    check.expectEqual(
        BenchEvents.resolveLogPath("$HOME/r.log", manifestDirectory: "/m",
                                   environment: ["HOME": "/tmp/h"]),
        "/tmp/h/r.log", "event log $VAR resolves")
    check.expectEqual(
        BenchEvents.resolveLogPath("${ARENA}/r.log", manifestDirectory: "/m",
                                   environment: ["ARENA": "/var/arena"]),
        "/var/arena/r.log", "event log ${VAR} resolves")
    check.expectEqual(
        BenchEvents.resolveLogPath("/abs/events.log", manifestDirectory: "/m",
                                   environment: [:]),
        "/abs/events.log", "event log absolute path stays")
    check.expectEqual(
        BenchEvents.resolveLogPath("tmp/events.log", manifestDirectory: "/repo/bench/arenabench",
                                   environment: [:]),
        "/repo/bench/arenabench/tmp/events.log", "event log relative path resolves against manifest")

    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"splash","data":{"x":120,"lives":4,"t":3.5}}"#),
        "落水，剩余生命 4", "event splash nested data")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"splash","lives":4}"#),
        "落水，剩余生命 4", "event splash flat data")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"splash","data":{"x":1}}"#),
        "落水", "event splash without lives")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"fish","data":{"got":3,"t":12.4}}"#),
        "吃到鱼（累计 3）", "event fish count")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"fish","data":{"got":3,"total":9}}"#),
        "吃到鱼（3/9）", "event fish with total")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"undo","data":{"ink":1200}}"#),
        "已撤销上一笔，剩余墨水 1200", "event undo")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"erase","data":{"ink":900}}"#),
        "已擦除一笔，剩余墨水 900", "event erase")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"stroke","data":{"len":640,"ink":1200,"n":12,"x0":300,"t":8.2}}"#),
        "完成一笔（点数 12，长度 640，墨水 1200）", "event stroke")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"stroke","data":{"x0":10,"t":1}}"#),
        "完成一笔", "event stroke without details")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"ink","data":{"ink":1200}}"#),
        "剩余墨水 1200", "event ink")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"ink","value":80}"#),
        "剩余墨水 80", "event ink flat value")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"ink","data":{}}"#),
        "墨水变化", "event ink without amount")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"end","data":{"win":true,"why":"home","score":900,"time":30.2,"inkUsed":0.4,"falls":0,"hits":0,"fish":3,"strokes":2}}"#),
        "游戏结束（过关，原因 home，得分 900）", "event end win")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"end","data":{"win":false,"why":"drown","score":0}}"#),
        "游戏结束（未过关，原因 drown，得分 0）", "event end lose")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"end","data":{}}"#),
        "游戏结束", "event end empty")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"icicle_hit","data":{"hits":2,"t":10.5}}"#),
        "icicle_hit（hits=2）", "event unknown type skips time")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"go","data":{"t":6.1}}"#),
        "go", "event unknown type without fields")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"custom","data":{"z":1,"a":"x","m":true,"b":2.5,"c":3,"d":4}}"#),
        "custom（a=x，b=2.5，c=3，d=4）", "event unknown type sorts and caps fields")
    check.expectEqual(
        BenchEvents.describe(line: #"{"kind":"note","message":"hi"}"#),
        "note（message=hi）", "event kind fallback")
    check.expectEqual(
        BenchEvents.describe(line: #"{"type":"error","data":{"message":"boom"}}"#),
        "error（message=boom）", "event error message")
    check.expectEqual(BenchEvents.describe(line: "{not json"), nil, "event invalid json ignored")
    check.expectEqual(BenchEvents.describe(line: "   "), nil, "event blank line ignored")
    check.expectEqual(BenchEvents.describe(line: "[1,2]"), nil, "event non-object ignored")
    check.expectEqual(BenchEvents.describe(line: #"{"data":{"x":1}}"#), nil, "event missing type ignored")
    check.expectEqual(BenchEvents.describe(line: #"{"type":"  "}"#), nil, "event empty type ignored")
    check.expectEqual(BenchEvents.describe(line: #"{"type":5}"#), nil, "event non-string type ignored")
    let longValue = String(repeating: "长", count: 120)
    let longSummary = BenchEvents.describe(line: #"{"type":"long","data":{"text":"\#(longValue)"}}"#)
    check.expectEqual(longSummary?.count, 80, "event summary truncated to limit")
    check.expect(longSummary?.hasSuffix("…") == true, "event summary ends with ellipsis")

    check.expectEqual(BenchEvents.merge([]), nil, "merge empty events is nil")
    check.expectEqual(BenchEvents.merge(["", "  "]), nil, "merge blank events is nil")
    check.expectEqual(BenchEvents.merge(["落水，剩余生命 4"]),
                      "游戏事件：落水，剩余生命 4", "merge single event")
    check.expectEqual(BenchEvents.merge(["a", "b", "c"]),
                      "游戏事件：a；b；c", "merge joins with semicolons")
    check.expectEqual(BenchEvents.merge(["e1", "e2", "e3", "e4", "e5", "e6", "e7", "e8"]),
                      "游戏事件：e3；e4；e5；e6；e7；e8", "merge keeps newest six events")
    let longEvents = (1...6).map { index in
        "事件\(index)" + String(repeating: "x", count: 70)
    }
    let longMerged = BenchEvents.merge(longEvents) ?? ""
    check.expect(longMerged.count <= 300, "merged events respect length cap")
    check.expect(longMerged.contains("事件6"), "merged events drop oldest first")
    check.expect(!longMerged.contains("事件1"), "merged events drop leading batch")

    do {
        let tmp = FileManager.default.temporaryDirectory
            .appendingPathComponent("bench-events-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let file = tmp.appendingPathComponent("result.json.log")
        let path = file.path
        func append(_ text: String) -> Bool {
            if !FileManager.default.fileExists(atPath: path) {
                return (try? Data(text.utf8).write(to: file)) != nil
            }
            guard let handle = try? FileHandle(forWritingTo: file) else { return false }
            defer { try? handle.close() }
            do {
                try handle.seekToEnd()
                try handle.write(contentsOf: Data(text.utf8))
                return true
            } catch {
                return false
            }
        }

        let log = BenchEventLog(path: path)
        check.expect(log.nextLines().isEmpty, "event log missing file yields nothing")

        let strokeLine = #"{"type":"stroke","data":{"n":3}}"#
        check.expect(append(strokeLine + "\n"), "event log create file")
        check.expectEqual(log.nextLines(), [strokeLine], "event log reads first complete line")
        check.expect(log.nextLines().isEmpty, "event log is incremental")

        let endLine = #"{"type":"end","data":{}}"#
        check.expect(append(endLine), "event log append partial line")
        check.expect(log.nextLines().isEmpty, "event log buffers partial line")
        check.expect(append("\n"), "event log complete partial line")
        check.expectEqual(log.nextLines(), [endLine], "event log returns completed line")

        check.expect(append("line-a\r\nline-b\r\n\n  \n"), "event log append batch")
        check.expectEqual(log.nextLines(), ["line-a", "line-b"], "event log splits crlf and skips blanks")

        let undoLine = #"{"type":"undo"}"#
        check.expect((try? Data((undoLine + "\n").utf8).write(to: file)) != nil, "event log truncate")
        check.expectEqual(log.nextLines(), [undoLine], "event log resets offset after truncation")

        let tailFile = tmp.appendingPathComponent("tail.json.log")
        let tailPath = tailFile.path
        check.expect((try? Data((#"{"type":"start"}"# + "\n").utf8).write(to: tailFile)) != nil,
                     "event log tail create file")
        let tail = BenchEventLog(path: tailPath)
        tail.seekToEnd()
        check.expect(tail.nextLines().isEmpty, "event log seek to end skips old lines")
        if let handle = try? FileHandle(forWritingTo: tailFile) {
            try? handle.seekToEnd()
            try? handle.write(contentsOf: Data((#"{"type":"splash","data":{"lives":2}}"# + "\n").utf8))
            try? handle.close()
        }
        check.expectEqual(tail.nextLines(), [#"{"type":"splash","data":{"lives":2}}"#],
                          "event log reads only lines after seek")

        check.expect(append(#"{"type":"go"}"# + "\n"), "event log recreate append")
        check.expect(!log.nextLines().isEmpty, "event log detects recreated file")
    }

    let repoRoot = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let manifestPath = repoRoot.appendingPathComponent("bench/arenabench/manifest.json").path
    if let manifest = try? ArenaBenchManifest.load(path: manifestPath) {
        check.expectEqual(manifest.name, "client-arenabench", "arenabench manifest name")
        check.expectEqual(manifest.cases.count, 37, "arenabench manifest case count")
        let penguin = manifest.cases.first { $0.name == "arena-a2-penguin-l1" }
        let cups = manifest.cases.first { $0.name == "arena-a1-cups-l1" }
        check.expectEqual(penguin?.eventLog,
                          "~/Library/Caches/gamma-skydive-arena/result.json.log",
                          "penguin case event_log")
        check.expectEqual(cups?.eventLog, nil, "cups case has no event_log")
    } else {
        check.expect(false, "arenabench manifest loads")
    }
}
