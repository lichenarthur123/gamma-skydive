import Foundation

/// Offline step benchmark. Follows SGLive's `bench/sts_steps.py`: frozen inputs,
/// one explicit check per case, and a report built from pass rate plus latency.
/// This file is pure: it loads manifests, parses fixture element lines and scores
/// one action. The CLI owns the network call.
public struct BenchManifest: Codable, Sendable {
    public var name: String
    public var cases: [BenchCase]

    public init(name: String, cases: [BenchCase]) {
        self.name = name
        self.cases = cases
    }

    public static func load(path: String) throws -> BenchManifest {
        let url = URL(fileURLWithPath: path.expandingTilde)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BenchError.unreadable(path)
        }
        do {
            return try JSONDecoder().decode(BenchManifest.self, from: data)
        } catch {
            throw BenchError.invalidManifest("\(error)")
        }
    }
}

public struct BenchCase: Codable, Sendable {
    public var name: String
    public var task: String
    /// Screenshot path, relative to the manifest.
    public var image: String
    /// Element table lines exactly as the server would receive them.
    public var elements: [String]
    public var history: [HistoryItem]?
    public var notes: String?
    public var width: Int
    public var height: Int
    public var expect: BenchExpectation

    public init(name: String, task: String, image: String, elements: [String],
                history: [HistoryItem]? = nil, notes: String? = nil,
                width: Int, height: Int, expect: BenchExpectation)
    {
        self.name = name
        self.task = task
        self.image = image
        self.elements = elements
        self.history = history
        self.notes = notes
        self.width = width
        self.height = height
        self.expect = expect
    }
}

/// What the first action of a case must be. Exactly one of `element` / `point`
/// is used for target verbs; `textContains` narrows text verbs.
public struct BenchExpectation: Codable, Equatable, Sendable {
    public var verb: String
    public var element: Int?
    /// `[x, y]` in screenshot pixels.
    public var point: [Int]?
    /// Allowed distance for `point`, default 48 px.
    public var radius: Int?
    public var textContains: String?

    public init(verb: String, element: Int? = nil, point: [Int]? = nil,
                radius: Int? = nil, textContains: String? = nil)
    {
        self.verb = verb
        self.element = element
        self.point = point
        self.radius = radius
        self.textContains = textContains
    }
}

public enum BenchError: Error, CustomStringConvertible, Equatable {
    case unreadable(String)
    case invalidManifest(String)
    case badCase(String)

    public var description: String {
        switch self {
        case .unreadable(let p): return "cannot read manifest: \(p)"
        case .invalidManifest(let m): return "invalid manifest: \(m)"
        case .badCase(let m): return "invalid case: \(m)"
        }
    }
}

public struct BenchScore: Equatable, Sendable {
    public var pass: Bool
    public var reason: String

    public init(pass: Bool, reason: String) {
        self.pass = pass
        self.reason = reason
    }
}

public enum BenchScorer {
    /// Checks one parsed action against the case expectation. `table` only
    /// supplies centers so an element target can satisfy a point expectation.
    public static func score(_ action: Action, expectation: BenchExpectation,
                             table: ElementTable) -> BenchScore
    {
        guard action.verb.rawValue == expectation.verb else {
            return BenchScore(pass: false,
                              reason: "verb \(action.verb.rawValue) != \(expectation.verb)")
        }

        if let n = expectation.element {
            guard let got = action.elementNumber else {
                return BenchScore(pass: false, reason: "expected element #\(n), got \(targetName(action))")
            }
            guard got == n else {
                return BenchScore(pass: false, reason: "element #\(got) != #\(n)")
            }
        }

        if let p = expectation.point {
            guard p.count == 2 else {
                return BenchScore(pass: false, reason: "expectation point must be [x, y]")
            }
            let radius = expectation.radius ?? 48
            guard let got = targetPoint(action, table: table) else {
                return BenchScore(pass: false, reason: "expected a point near \(p[0]),\(p[1])")
            }
            let distance = hypot(Double(got.x - p[0]), Double(got.y - p[1]))
            guard distance <= Double(radius) else {
                return BenchScore(pass: false,
                                  reason: "point \(got.x),\(got.y) is \(Int(distance.rounded())) px "
                                      + "from \(p[0]),\(p[1]) (radius \(radius))")
            }
        }

        if let need = expectation.textContains {
            guard let text = action.text, text.contains(need) else {
                return BenchScore(pass: false,
                                  reason: "text \(action.text.map { "\"\($0)\"" } ?? "nil") "
                                      + "does not contain \"\(need)\"")
            }
        }

        return BenchScore(pass: true, reason: "ok")
    }

    private static func targetPoint(_ action: Action, table: ElementTable) -> Point? {
        switch action.target {
        case .point(let p):
            return p
        case .element(let n):
            guard let e = table.resolve(n), e.center.count == 2 else { return nil }
            return Point(Int(e.center[0].rounded()), Int(e.center[1].rounded()))
        case nil:
            return nil
        }
    }

    private static func targetName(_ action: Action) -> String {
        switch action.target {
        case .element(let n): return "#\(n)"
        case .point(let p): return "\(p.x),\(p.y)"
        case nil: return "no target"
        }
    }
}

/// Parses the wire element lines a fixture declares into a table, so scoring can
/// turn `click #3` into the center the server saw. Unknown or malformed lines are
/// skipped rather than failing the whole case.
public enum BenchTable {
    public static func build(from lines: [String]) -> ElementTable {
        var elements: [Element] = []
        for line in lines {
            guard let n = number(in: line), let center = center(in: line) else { continue }
            elements.append(Element(
                n: n,
                pid: 0,
                role: role(in: line),
                label: label(in: line),
                value: "",
                box: [Double(center.x), Double(center.y), 1, 1],
                center: [Double(center.x), Double(center.y)],
                enabled: true,
                secure: false,
                window: ""
            ))
        }
        return ElementTable(frameID: "bench", builtAt: 0, elements: elements)
    }

    static func number(in line: String) -> Int? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("#") else { return nil }
        let digits = trimmed.dropFirst().prefix { $0.isNumber }
        return digits.isEmpty ? nil : Int(digits)
    }

    static func center(in line: String) -> Point? {
        guard let at = line.lastIndex(of: "@") else { return nil }
        let tail = line[line.index(after: at)...]
        let parts = tail.split(separator: ",")
        guard parts.count == 2, let x = Int(parts[0].trimmingCharacters(in: .whitespaces)),
              let y = Int(parts[1].trimmingCharacters(in: .whitespaces))
        else { return nil }
        return Point(x, y)
    }

    static func role(in line: String) -> String {
        let parts = line.split(separator: " ")
        guard parts.count >= 2 else { return "unknown" }
        return String(parts[1])
    }

    static func label(in line: String) -> String {
        guard let first = line.firstIndex(of: "\""),
              let last = line.lastIndex(of: "\""), first < last
        else { return "" }
        return String(line[line.index(after: first)..<last])
    }
}

/// Full-task benchmark manifest. A case runs the whole client loop against the
/// live desktop and is judged on the loop outcome, not on a single action.
/// Contract: `docs/bench.md` §3.2.
public struct ArenaBenchManifest: Codable, Sendable {
    public var name: String
    public var cases: [ArenaBenchCase]

    public init(name: String, cases: [ArenaBenchCase]) {
        self.name = name
        self.cases = cases
    }

    public static func load(path: String) throws -> ArenaBenchManifest {
        let url = URL(fileURLWithPath: path.expandingTilde)
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BenchError.unreadable(path)
        }
        let manifest: ArenaBenchManifest
        do {
            manifest = try JSONDecoder().decode(ArenaBenchManifest.self, from: data)
        } catch {
            throw BenchError.invalidManifest("\(error)")
        }
        try validate(manifest)
        return manifest
    }

    public static func validate(_ manifest: ArenaBenchManifest) throws {
        guard !manifest.cases.isEmpty else {
            throw BenchError.invalidManifest("manifest has no cases")
        }
        let names = manifest.cases.map(\.name)
        guard Set(names).count == names.count else {
            throw BenchError.invalidManifest("case names must be unique")
        }
        for c in manifest.cases {
            if let n = c.maxSteps, !(1...500).contains(n) {
                throw BenchError.invalidManifest("case \(c.name): maxSteps must be 1-500")
            }
            if let outcome = c.expect.outcome, !ArenaBenchScorer.outcomes.contains(outcome) {
                throw BenchError.invalidManifest("case \(c.name): unknown outcome \(outcome)")
            }
            if c.expect.outcome == nil, c.verify == nil {
                throw BenchError.invalidManifest(
                    "case \(c.name): expect.outcome or verify is required")
            }
            if let verify = c.verify {
                if verify.command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    throw BenchError.invalidManifest("case \(c.name): verify.command is empty")
                }
                if let ms = verify.timeoutMs, !(1...60_000).contains(ms) {
                    throw BenchError.invalidManifest(
                        "case \(c.name): verify.timeoutMs must be 1-60000")
                }
            }
            let commands = (c.setup ?? []) + (c.teardown ?? [])
            if commands.contains(where: {
                $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }) {
                throw BenchError.invalidManifest(
                    "case \(c.name): setup/teardown contains an empty command")
            }
            if let eventLog = c.eventLog,
               eventLog.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            {
                throw BenchError.invalidManifest("case \(c.name): event_log is empty")
            }
        }
    }
}

public struct ArenaBenchCase: Codable, Sendable {
    public var name: String
    public var task: String
    /// App or folder opened before the task runs; resolved by `OpenTarget`.
    public var app: String?
    /// Overrides `loop.max_steps` for this case.
    public var maxSteps: Int?
    /// Shell commands run before every run; the first non-zero exit starts nothing.
    public var setup: [String]?
    /// Shell commands run after every run, even after a failure.
    public var teardown: [String]?
    /// State check run after the loop; a non-zero exit fails the run.
    public var verify: ArenaBenchVerify?
    /// Optional JSONL event log (e.g. an arena page's `/__log` output) tailed
    /// during the run and injected into the loop as observation notes.
    public var eventLog: String?
    public var expect: ArenaBenchExpectation

    enum CodingKeys: String, CodingKey {
        case name, task, app, maxSteps, setup, teardown, verify, expect
        case eventLog = "event_log"
    }

    public init(name: String, task: String, app: String? = nil, maxSteps: Int? = nil,
                setup: [String]? = nil, teardown: [String]? = nil,
                verify: ArenaBenchVerify? = nil,
                eventLog: String? = nil,
                expect: ArenaBenchExpectation = ArenaBenchExpectation())
    {
        self.name = name
        self.task = task
        self.app = app
        self.maxSteps = maxSteps
        self.setup = setup
        self.teardown = teardown
        self.verify = verify
        self.eventLog = eventLog
        self.expect = expect
    }
}

/// Shell command whose exit status is the state check. `timeoutMs` defaults to 10 s.
public struct ArenaBenchVerify: Codable, Equatable, Sendable {
    public var command: String
    public var timeoutMs: Int?

    public init(command: String, timeoutMs: Int? = nil) {
        self.command = command
        self.timeoutMs = timeoutMs
    }
}

/// What a full-task run must satisfy. Both fields are optional; at least one of
/// `outcome` or the case's `verify` is required. `reasonContains` checks the loop
/// reason, which for `done` is the model's own summary.
public struct ArenaBenchExpectation: Codable, Equatable, Sendable {
    public var outcome: String?
    public var reasonContains: String?

    public init(outcome: String? = nil, reasonContains: String? = nil) {
        self.outcome = outcome
        self.reasonContains = reasonContains
    }
}

public enum ArenaBenchScorer {
    public static let outcomes = ["done", "failed", "stopped", "no_progress", "exhausted"]

    /// Every stated constraint must hold. `verified` is the case `verify` result,
    /// nil when the case has none.
    public static func score(outcome: String, reason: String,
                             expectation: ArenaBenchExpectation,
                             verified: Bool? = nil) -> BenchScore
    {
        var failures: [String] = []
        if let want = expectation.outcome, outcome != want {
            failures.append("outcome \(outcome) != \(want)")
        }
        if let need = expectation.reasonContains, !reason.contains(need) {
            failures.append("reason \"\(reason)\" does not contain \"\(need)\"")
        }
        if let verified {
            if !verified { failures.append("verify failed") }
        } else if expectation.outcome == nil {
            failures.append("no expectation")
        }
        guard failures.isEmpty else {
            return BenchScore(pass: false, reason: failures.joined(separator: "; "))
        }
        return BenchScore(pass: true, reason: "ok")
    }
}

public struct ArenaBenchRunResult: Codable, Equatable, Sendable {
    public var scenario: String
    public var run: Int
    public var pass: Bool
    public var outcome: String
    public var steps: Int
    public var reason: String
    public var elapsedMS: Int
    /// `verify` result; nil when the case has no state check.
    public var verified: Bool?
    /// The loop reported `done` but the run failed its constraints.
    public var falseDone: Bool

    enum CodingKeys: String, CodingKey {
        case scenario = "case"
        case run, pass, outcome, steps, reason, elapsedMS, verified, falseDone
    }

    public init(scenario: String, run: Int, pass: Bool, outcome: String,
                steps: Int, reason: String, elapsedMS: Int,
                verified: Bool? = nil, falseDone: Bool = false)
    {
        self.scenario = scenario
        self.run = run
        self.pass = pass
        self.outcome = outcome
        self.steps = steps
        self.reason = reason
        self.elapsedMS = elapsedMS
        self.verified = verified
        self.falseDone = falseDone
    }
}

public struct ArenaBenchReport: Codable, Equatable, Sendable {
    public var manifest: String
    public var mode: String
    public var runs: Int
    public var passed: Int
    public var total: Int
    /// Runs where the loop said `done` but the constraints failed.
    public var falseDone: Int
    public var results: [ArenaBenchRunResult]

    public init(manifest: String, mode: String, runs: Int, passed: Int, total: Int,
                falseDone: Int = 0, results: [ArenaBenchRunResult])
    {
        self.manifest = manifest
        self.mode = mode
        self.runs = runs
        self.passed = passed
        self.total = total
        self.falseDone = falseDone
        self.results = results
    }
}

public enum BenchStats {
    /// Nearest-rank percentile over integer milliseconds.
    public static func percentile(_ values: [Int], _ p: Double) -> Int {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        let rank = Int((p * Double(sorted.count)).rounded(.up)) - 1
        return sorted[min(max(rank, 0), sorted.count - 1)]
    }
}

public struct BenchRunResult: Codable, Equatable, Sendable {
    public var scenario: String
    public var run: Int
    public var pass: Bool
    public var reason: String
    public var firstActionMS: Int

    enum CodingKeys: String, CodingKey {
        case scenario = "case"
        case run, pass, reason, firstActionMS
    }

    public init(scenario: String, run: Int, pass: Bool, reason: String, firstActionMS: Int) {
        self.scenario = scenario
        self.run = run
        self.pass = pass
        self.reason = reason
        self.firstActionMS = firstActionMS
    }
}

public struct BenchReport: Codable, Equatable, Sendable {
    public var manifest: String
    public var runs: Int
    public var passed: Int
    public var total: Int
    public var p50MS: Int
    public var p90MS: Int
    public var results: [BenchRunResult]

    public init(manifest: String, runs: Int, passed: Int, total: Int,
                p50MS: Int, p90MS: Int, results: [BenchRunResult])
    {
        self.manifest = manifest
        self.runs = runs
        self.passed = passed
        self.total = total
        self.p50MS = p50MS
        self.p90MS = p90MS
        self.results = results
    }
}
