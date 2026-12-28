import AppKit
import Foundation
import GammaSkydiveCore
import GammaSkydivePlatform
import GammaSkydiveTransport

/// Runs `gamma-skydive bench --arena`: each case drives the whole client loop
/// against the live desktop, then a shell `verify` command checks the resulting
/// state. Contract: `docs/bench.md` §3.2 and §4.1.
enum ArenaBenchRunner {
    private static var manifestDirectory = ""

    private final class CurrentRun {
        var session: SessionState?
        var loop: Loop?
        var cancelled = false
    }

    private struct ShellResult {
        var code: Int32
        var output: String
        var timedOut: Bool
    }

    static func execute(manifest path: String, runs: Int, only: String?,
                        configPath: String?, json: Bool, mode modeName: String?,
                        yes: Bool) async -> Int32
    {
        let manifest: ArenaBenchManifest
        do {
            manifest = try ArenaBenchManifest.load(path: path)
        } catch {
            Command.err("\(error)")
            return 2
        }
        manifestDirectory = URL(fileURLWithPath: path.expandingTilde)
            .deletingLastPathComponent().standardizedFileURL.path

        var cfg: Config
        do {
            cfg = try Config.load(path: configPath)
            try cfg.validate()
        } catch {
            Command.err("config error: \(error)")
            return 1
        }

        let mode = modeName ?? cfg.input.mode
        guard mode == "dry_run" || mode == "drive" else {
            Command.err("unknown mode: \(mode)")
            return 2
        }
        if mode == "drive" && !yes {
            Command.err("drive mode injects real input; pass --yes to confirm")
            return 2
        }
        cfg.input.mode = mode

        let cases = only.map { name in manifest.cases.filter { $0.name == name } } ?? manifest.cases
        guard !cases.isEmpty else {
            Command.err(only.map { "no case named \($0)" } ?? "manifest has no cases")
            return 2
        }

        let clock = SessionClock()
        let capturer = ScreenCapturer(config: cfg, clock: clock)
        let elements = AXElementSource(options: cfg.ax)
        let runner = MacActionRunner(config: cfg, clock: clock, ax: elements,
                                     mode: mode == "drive" ? .drive : .dryRun)

        let client: ModelClient
        do {
            client = try ModelClient(config: cfg)
        } catch {
            Command.err("transport error: \(error)")
            return 1
        }

        if client.endpoint.isCloud {
            log("endpoint cloud (\(client.endpoint.baseURL), model \(client.endpoint.model ?? ""))")
        } else {
            // A model worker that is still warming up answers nothing, and every
            // case would end as no_progress instead of a real measurement.
            let readiness = await client.ready()
            if readiness.status != 200 || !readiness.body.contains("\"status\":\"ready\"") {
                let detail = String(readiness.body.prefix(200))
                Command.err("server not ready (\(readiness.status)): \(detail)")
                return 2
            }
        }

        do {
            try await capturer.start()
        } catch {
            Command.err("capture failed: \(error)")
            Command.err("run `gamma-skydive doctor` and grant Screen Recording")
            return 1
        }

        let current = CurrentRun()
        let tap = UserInputTap(clock: clock, tolerance: cfg.gate.pointerTolerance)
        tap.agentBusy = {
            guard let s = current.session else { return false }
            return s.status == .running || s.status == .waitingConfirm
        }
        tap.onInterrupt = {
            guard let s = current.session else { return }
            s.pause(.userInput, at: clock.now())
            log("paused: user input (esc twice to resume; bench stops in 15 s)")
            // An unattended bench must not wait forever for a human.
            Task {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                if s.status == .paused {
                    current.cancelled = true
                    s.stop()
                    current.loop?.stop()
                    log("stopped: user input paused the bench")
                }
            }
        }
        tap.onKill = {
            current.cancelled = true
            current.session?.stop()
            current.loop?.stop()
            log("stopped: kill switch")
        }
        tap.onEscape = {
            guard let s = current.session, s.status == .paused else {
                log("esc: press again to stop")
                return
            }
            if s.canResume(now: clock.now(), hold: 1.0) {
                s.resume()
                log("resumed: press esc twice to stop")
            } else {
                log("esc: paused, wait 1 s then press esc again to resume")
            }
        }
        if !tap.start() { log("input tap unavailable, SIGINT still stops the bench") }

        SignalHub.shared.install {
            current.cancelled = true
            current.session?.stop()
            current.loop?.stop()
            log("stopped: signal")
        }

        defer {
            tap.stop()
            capturer.stop()
            runner.releaseHeld()
            client.cancel()
        }

        let count = max(1, runs)
        var results: [ArenaBenchRunResult] = []
        if !json {
            print("arenabench \(manifest.name)  \(cases.count) cases x \(count) runs mode \(mode)")
        }

        for benchCase in cases {
            if current.cancelled { break }

            var caseConfig = cfg
            if let maxSteps = benchCase.maxSteps { caseConfig.loop.maxSteps = maxSteps }

            var opened = false
            for run in 1...count {
                if current.cancelled { break }

                if let failure = runCommands(benchCase.setup, timeoutMs: 15_000) {
                    _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
                    let result = ArenaBenchRunResult(
                        scenario: benchCase.name, run: run, pass: false, outcome: "not_started",
                        steps: 0, reason: "setup failed: \(failure)", elapsedMS: 0)
                    results.append(result)
                    if !json { print("  [FAIL] \(benchCase.name)  setup failed: \(failure)") }
                    continue
                }

                if let app = benchCase.app, !app.isEmpty {
                    guard let target = OpenTarget.resolve(app) else {
                        _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
                        let result = ArenaBenchRunResult(
                            scenario: benchCase.name, run: run, pass: false, outcome: "not_started",
                            steps: 0, reason: "cannot resolve app: \(app)", elapsedMS: 0)
                        results.append(result)
                        if !json { print("  [FAIL] \(benchCase.name)  cannot resolve app \(app)") }
                        continue
                    }
                    if !opened {
                        if let failure = AppLauncher.open(target, activate: true) {
                            _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
                            let result = ArenaBenchRunResult(
                                scenario: benchCase.name, run: run, pass: false, outcome: "not_started",
                                steps: 0, reason: "cannot open \(app): \(failure)",
                                elapsedMS: 0)
                            results.append(result)
                            if !json {
                                print("  [FAIL] \(benchCase.name)  cannot open \(app)")
                            }
                            continue
                        }
                        opened = true
                    } else {
                        _ = AppLauncher.open(target, activate: true)
                    }
                    if !(await waitFrontmost(target, timeout: 8.0)) {
                        _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
                        let result = ArenaBenchRunResult(
                            scenario: benchCase.name, run: run, pass: false, outcome: "not_started",
                            steps: 0, reason: "\(app) did not become frontmost", elapsedMS: 0)
                        results.append(result)
                        if !json {
                            print("  [FAIL] \(benchCase.name)  \(app) did not become frontmost")
                        }
                        continue
                    }
                    // Activation returns before the app has laid out its window;
                    // a frame taken too early shows an empty content area.
                    try? await Task.sleep(nanoseconds: 600_000_000)
                    // The first step reads the newest frame; require one captured
                    // after activation so the model never plans on the previous app.
                    let mark = clock.now()
                    if let frame = capturer.latest(after: mark, waitMs: 3000), frame.ts > mark {
                        // Fresh frame captured after activation.
                    } else {
                        log("warning: \(benchCase.name): no frame after app activation")
                    }
                }

                let eventLog: BenchEventLog? = benchCase.eventLog.flatMap { raw in
                    let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return nil }
                    let resolved = BenchEvents.resolveLogPath(
                        trimmed, manifestDirectory: manifestDirectory)
                    let log = BenchEventLog(path: resolved)
                    log.seekToEnd()
                    return log
                }

                let session = SessionState(id: SessionState.newID(), task: benchCase.task)
                let recorder: Recorder
                do {
                    recorder = try JSONLRecorder(root: cfg.log.dir, session: session.id)
                } catch {
                    Command.err("cannot open log dir: \(error)")
                    _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
                    return 1
                }

                let loop = Loop(deps: .init(
                    config: caseConfig, clock: clock, source: capturer, elements: elements,
                    transport: client, runner: runner, confirmer: AlwaysAllowConfirmer(),
                    recorder: recorder, caps: Set(Verb.allCases), knownApps: Apps.known,
                    stepObservation: eventLog.map { log -> (() -> String?) in
                        {
                            BenchEvents.merge(log.nextLines().compactMap {
                                BenchEvents.describe(line: $0)
                            })
                        }
                    }))
                current.session = session
                current.loop = loop
                if !json { loop.onEvent = { log($0) } }

                let started = Date()
                let taskResult = await loop.run(task: benchCase.task, session: session)
                let elapsed = Int(Date().timeIntervalSince(started) * 1000)

                let verifyRun = benchCase.verify.map {
                    runShell($0.command, timeoutMs: $0.timeoutMs ?? 10_000)
                }
                let verified = verifyRun.map { !$0.timedOut && $0.code == 0 }
                var score = ArenaBenchScorer.score(
                    outcome: taskResult.outcome.rawValue, reason: taskResult.reason,
                    expectation: benchCase.expect, verified: verified)
                if let verifyRun, verified == false {
                    let detail = verifyRun.timedOut
                        ? "verify timeout"
                        : "verify exit \(verifyRun.code): \(tail(verifyRun.output))"
                    score = BenchScore(pass: false,
                                       reason: score.pass ? detail : "\(score.reason); \(detail)")
                }
                let falseDone = taskResult.outcome == .done && !score.pass

                let result = ArenaBenchRunResult(
                    scenario: benchCase.name, run: run, pass: score.pass,
                    outcome: taskResult.outcome.rawValue, steps: taskResult.steps,
                    reason: score.pass ? taskResult.reason : "\(score.reason) — \(taskResult.reason)",
                    elapsedMS: elapsed, verified: verified, falseDone: falseDone)
                results.append(result)

                if !json {
                    let verifyNote = verified.map { $0 ? "  verify ok" : "  verify failed" } ?? ""
                    let note = score.pass ? verifyNote : "  \(score.reason)"
                    print("  [\(score.pass ? "ok" : "FAIL")] \(benchCase.name)  "
                          + "\(taskResult.outcome.rawValue) \(taskResult.steps) steps  "
                          + "\(elapsed) ms\(note)")
                }

                _ = runCommands(benchCase.teardown, timeoutMs: 15_000)
            }
        }

        if current.cancelled {
            Command.err("bench stopped by user")
            return 1
        }
        let report = ArenaBenchReport(
            manifest: manifest.name,
            mode: mode,
            runs: count,
            passed: results.filter(\.pass).count,
            total: results.count,
            falseDone: results.filter(\.falseDone).count,
            results: results)

        if json {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            if let data = try? encoder.encode(report), let text = String(data: data, encoding: .utf8) {
                print(text)
            }
        } else {
            let falseNote = report.falseDone > 0 ? ", \(report.falseDone) false done" : ""
            print("\(report.passed)/\(report.total) runs passed\(falseNote)")
        }
        return report.passed == report.total ? 0 : 1
    }

    /// Runs each command in the user's login shell; returns the first failure.
    private static func runCommands(_ commands: [String]?, timeoutMs: Int) -> String? {
        guard let commands, !commands.isEmpty else { return nil }
        for command in commands {
            let result = runShell(command, timeoutMs: timeoutMs)
            if result.timedOut {
                return "timeout: \(tail(command))"
            }
            if result.code != 0 {
                let output = tail(result.output)
                return output.isEmpty
                    ? "exit \(result.code): \(tail(command))"
                    : "exit \(result.code): \(tail(command)) — \(output)"
            }
        }
        return nil
    }

    private static func runShell(_ command: String, timeoutMs: Int) -> ShellResult {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-lc", command]
        process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        if !manifestDirectory.isEmpty { env["GAMMA_SKYDIVE_MANIFEST_DIR"] = manifestDirectory }
        process.environment = env
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        let done = DispatchSemaphore(value: 0)
        process.terminationHandler = { _ in done.signal() }
        do {
            try process.run()
        } catch {
            return ShellResult(code: -1, output: "\(error)", timedOut: false)
        }

        var timedOut = false
        if done.wait(timeout: .now() + .milliseconds(timeoutMs)) == .timedOut {
            timedOut = true
            process.terminate()
            if done.wait(timeout: .now() + 1) == .timedOut {
                kill(process.processIdentifier, SIGKILL)
                _ = done.wait(timeout: .now() + 1)
            }
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        return ShellResult(code: process.terminationStatus,
                           output: String(data: data, encoding: .utf8) ?? "",
                           timedOut: timedOut)
    }

    private static func waitFrontmost(_ target: OpenTarget, timeout: TimeInterval) async -> Bool {
        let want = bundleID(for: target)
        guard let want else { return true }
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == want { return true }
            // `open -a` does not always bring an already-running app forward;
            // activating it directly is reliable and keeps the run off the
            // previous app's window.
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: want).first {
                _ = app.activate(options: [.activateAllWindows])
            }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        return false
    }

    private static func bundleID(for target: OpenTarget) -> String? {
        switch target {
        case .folder: return "com.apple.finder"
        case .app(let path): return Bundle(path: path)?.bundleIdentifier
        }
    }

    private static func tail(_ text: String) -> String {
        let line = text.split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .last(where: { !$0.isEmpty }) ?? ""
        return String(line.prefix(160))
    }
}
