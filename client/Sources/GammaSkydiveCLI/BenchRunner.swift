import Foundation
import GammaSkydiveCore
import GammaSkydiveTransport

/// Runs `gamma-skydive bench`: one `/v1/chat/completions` per case per run,
/// scoring only the first action. See `docs/bench.md` for the manifest contract.
enum BenchRunner {
    static func execute(manifest path: String, runs: Int, only: String?,
                        configPath: String?, json: Bool) async -> Int32
    {
        let manifest: BenchManifest
        do {
            manifest = try BenchManifest.load(path: path)
        } catch {
            Command.err("\(error)")
            return 2
        }

        var cfg: Config
        do {
            cfg = try Config.load(path: configPath)
            try cfg.validate()
        } catch {
            Command.err("config error: \(error)")
            return 1
        }

        let cases = only.map { name in manifest.cases.filter { $0.name == name } } ?? manifest.cases
        guard !cases.isEmpty else {
            Command.err(only.map { "no case named \($0)" } ?? "manifest has no cases")
            return 2
        }

        let client: ModelClient
        do {
            client = try ModelClient(baseURL: cfg.transport.baseURL,
                                     token: ProcessInfo.processInfo.environment["GAMMA_SKYDIVE_TOKEN"],
                                     config: cfg.transport)
        } catch {
            Command.err("transport error: \(error)")
            return 1
        }

        let base = URL(fileURLWithPath: path.expandingTilde).deletingLastPathComponent()
        let count = max(1, runs)
        var results: [BenchRunResult] = []

        if !json { print("bench \(manifest.name)  \(cases.count) cases x \(count) runs") }

        for (index, benchCase) in cases.enumerated() {
            let imageURL = benchCase.image.hasPrefix("/")
                ? URL(fileURLWithPath: benchCase.image)
                : base.appendingPathComponent(benchCase.image)
            guard let image = try? Data(contentsOf: imageURL) else {
                results.append(BenchRunResult(scenario: benchCase.name, run: 1, pass: false,
                                              reason: "cannot read image: \(benchCase.image)",
                                              firstActionMS: 0))
                if !json { print("  [bad] \(benchCase.name): cannot read image \(benchCase.image)") }
                continue
            }

            let table = BenchTable.build(from: benchCase.elements)
            var caseResults: [BenchRunResult] = []
            for run in 1...count {
                let result = await runOnce(benchCase, image: image, table: table,
                                           caseIndex: index, run: run, client: client,
                                           prompt: cfg.prompt)
                caseResults.append(result)
                results.append(result)
            }
            if !json {
                let passed = caseResults.filter(\.pass).count
                let latencies = caseResults.map(\.firstActionMS).filter { $0 > 0 }
                let timing = latencies.isEmpty
                    ? "-"
                    : "\(BenchStats.percentile(latencies, 0.5)) ms"
                print("  [\(passed == count ? "ok" : "FAIL")] \(benchCase.name)  "
                      + "\(passed)/\(count)  first \(timing)")
                for failure in caseResults where !failure.pass {
                    print("         run \(failure.run): \(failure.reason)")
                }
            }
        }

        let latencies = results.map(\.firstActionMS).filter { $0 > 0 }
        let report = BenchReport(
            manifest: manifest.name,
            runs: count,
            passed: results.filter(\.pass).count,
            total: results.count,
            p50MS: BenchStats.percentile(latencies, 0.5),
            p90MS: BenchStats.percentile(latencies, 0.9),
            results: results
        )

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            print("\(report.passed)/\(report.total) runs passed, "
                  + "first action p50 \(report.p50MS) ms, p90 \(report.p90MS) ms")
        }
        return report.passed == report.total ? 0 : 1
    }

    private static func runOnce(_ benchCase: BenchCase, image: Data, table: ElementTable,
                                caseIndex: Int, run: Int, client: ModelClient,
                                prompt: Config.Prompt) async -> BenchRunResult
    {
        let request = PromptBuilder.stepRequest(
            task: benchCase.task,
            caps: Verb.allCases.map(\.rawValue).sorted(),
            elements: benchCase.elements,
            history: benchCase.history ?? [],
            notes: benchCase.notes ?? "",
            image: image,
            prompt: prompt)

        let started = Date()
        var finishReason: String?
        var buffer = CompletionLineBuffer()
        var parseFailure: String?

        func evaluate(_ line: String) -> BenchRunResult? {
            let elapsed = Int(Date().timeIntervalSince(started) * 1000)
            switch LineParser.parse(line) {
            case .success(let action):
                let score = BenchScorer.score(action, expectation: benchCase.expect, table: table)
                return BenchRunResult(scenario: benchCase.name, run: run, pass: score.pass,
                                      reason: score.pass ? "ok" : "\(score.reason) — act \(line)",
                                      firstActionMS: elapsed)
            case .failure(let error):
                if parseFailure == nil { parseFailure = "unparsable act \(line): \(error)" }
                return nil
            }
        }

        do {
            streamLoop: for try await event in client.stream(request) {
                switch event {
                case .content(let text):
                    for line in buffer.feed(text) {
                        if let result = evaluate(line) {
                            client.cancel()
                            return result
                        }
                    }
                case .finish(let reason):
                    finishReason = reason
                case .error(let payload):
                    client.cancel()
                    let error = InferenceError.stream(payload)
                    return BenchRunResult(scenario: benchCase.name, run: run, pass: false,
                                          reason: "stream error \(error)", firstActionMS: 0)
                case .done:
                    break streamLoop
                case .model, .usage:
                    continue
                }
            }
            for line in buffer.finish(finishReason: finishReason) {
                if let result = evaluate(line) {
                    client.cancel()
                    return result
                }
            }
        } catch {
            client.cancel()
            return BenchRunResult(scenario: benchCase.name, run: run, pass: false,
                                  reason: "stream error: \(error)", firstActionMS: 0)
        }
        client.cancel()
        if let parseFailure {
            return BenchRunResult(scenario: benchCase.name, run: run, pass: false,
                                  reason: parseFailure, firstActionMS: 0)
        }
        return BenchRunResult(scenario: benchCase.name, run: run, pass: false,
                              reason: "no action (finish \(finishReason ?? "missing"))",
                              firstActionMS: 0)
    }
}
