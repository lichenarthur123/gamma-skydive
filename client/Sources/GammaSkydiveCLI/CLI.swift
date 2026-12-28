import Darwin
import Foundation
import GammaSkydiveCore
import GammaSkydivePlatform
import GammaSkydiveTransport

@main
struct GammaSkydive {
    static func main() async {
        let code = await Command.run(Array(CommandLine.arguments.dropFirst()))
        exit(code)
    }
}

enum Command {
    static func run(_ args: [String]) async -> Int32 {
        guard let name = args.first, !name.hasPrefix("-") else {
            print(usage)
            return 2
        }
        let flags = Flags(args.dropFirst())
        switch name {
        case "doctor": return await doctor(flags)
        case "config": return config(flags)
        case "run": return await run(flags)
        case "bench": return await bench(flags)
        case "replay": return replay(flags)
        case "help", "--help", "-h":
            print(usage)
            return 0
        default:
            err("unknown command: \(name)")
            print(usage)
            return 2
        }
    }

    static let usage = """
    gamma-skydive <command> [options]

      doctor                     check permissions and server reachability
      config check               validate the config file
      run --task "..."           run one task
             [--mode dry_run|drive] [--yes] [--config PATH]
      bench --manifest PATH      score the first action on frozen screenshots
             [--runs N] [--case NAME] [--json] [--config PATH]
      bench --arena --manifest PATH
                                 run whole tasks through the client loop
             [--mode dry_run|drive] [--yes] [--runs N] [--case NAME]
             [--json] [--config PATH]
      replay <session>           print a recorded session step by step

    env: GAMMA_SKYDIVE_TOKEN      bearer token sent to the local server
         GAMMA_SKYDIVE_CLOUD_API_KEY  bearer key sent to the cloud endpoint
    """

    static func doctor(_ flags: Flags) async -> Int32 {
        var bad = false
        let path = flags.value("config") ?? Config.defaultPath
        let env = ProcessInfo.processInfo.environment
        print("config       \(path)")
        var cfg: Config?
        do {
            let loaded = try Config.load(path: flags.value("config"))
            try loaded.validate()
            let endpoint = try loaded.resolveEndpoint(environment: env, requireCloudAPIKey: false)
            print("             ok, endpoint \(endpoint.kind.rawValue), base_url \(endpoint.baseURL)")
            print("             input.mode \(loaded.input.mode)")
            cfg = loaded
        } catch {
            print("             FAILED: \(error)")
            bad = true
        }

        print("screen       \(ScreenCapturer.hasPermission ? "granted" : "DENIED")")
        print("accessibility \(AXPermission.trusted ? "granted" : "DENIED")")
        print("post events  \(CGEventPoster.canPost ? "granted" : "DENIED")")
        if !ScreenCapturer.hasPermission || !AXPermission.trusted || !CGEventPoster.canPost { bad = true }

        if let cfg {
            do {
                var probe = cfg.transport
                probe.timeoutMS = max(cfg.transport.connectMS, 1500)
                probe.firstByteMS = min(cfg.transport.firstByteMS, probe.timeoutMS)
                let endpoint = try cfg.resolveEndpoint(environment: env)
                if endpoint.isCloud {
                    print("endpoint     \(endpoint.kind.rawValue)")
                    print("base_url     \(endpoint.baseURL)")
                    print("model        \(endpoint.model ?? "")")
                    print("api_key      \(endpoint.token == nil ? "missing" : "configured")")
                    print("healthz      skipped (cloud endpoint has no /healthz)")
                    print("readyz       skipped (cloud endpoint has no /readyz)")
                } else {
                    let client = try ModelClient(endpoint: endpoint, config: probe)
                    let health = await client.health()
                    print("healthz      \(health.status) \(Self.brief(health.body))")
                    let ready = await client.ready()
                    print("readyz       \(ready.status) \(Self.brief(ready.body))")
                    if health.status != 200 || ready.status != 200 { bad = true }
                }
            } catch let error as EndpointResolutionError {
                if cfg.transport.endpoint == "cloud" {
                    let cloud = try? cfg.resolveEndpoint(environment: env, requireCloudAPIKey: false)
                    print("endpoint     cloud")
                    print("base_url     \(cloud?.baseURL ?? cfg.transport.cloud.baseURL)")
                    print("model        \(cloud?.model ?? cfg.transport.cloud.model)")
                    print("api_key      missing")
                }
                print("server       FAILED: \(error)")
                bad = true
            } catch {
                print("server       FAILED: \(error)")
                bad = true
            }
        }
        return bad ? 1 : 0
    }

    static func config(_ flags: Flags) -> Int32 {
        guard flags.positional.first == "check" else {
            err("usage: gamma-skydive config check [--config PATH]")
            return 2
        }
        let path = flags.value("config") ?? Config.defaultPath
        do {
            let cfg = try Config.load(path: flags.value("config"))
            try cfg.validate()
            let endpoint = try cfg.resolveEndpoint(requireCloudAPIKey: false)
            print("ok \(path)")
            print("capture \(cfg.capture.maxFPS) fps, max_edge \(cfg.capture.maxEdge), threshold \(cfg.capture.changeThreshold)")
            print("image   \(cfg.image.format) q\(cfg.image.quality)")
            print("ax      max_elements \(cfg.ax.maxElements), budget \(cfg.ax.budgetMS) ms")
            print("input   \(cfg.input.mode)")
            print("endpoint \(endpoint.kind.rawValue)")
            print("server  \(endpoint.baseURL)")
            if let model = endpoint.model {
                print("model   \(model)")
            }
            print("prompt  temperature \(cfg.prompt.temperature), top_p \(cfg.prompt.topP), "
                  + "max_tokens \(cfg.prompt.maxTokens), max_elements \(cfg.prompt.maxElements)")
            print("log     \(cfg.log.dir)")
            return 0
        } catch {
            err("config error: \(error)")
            return 1
        }
    }

    static func run(_ flags: Flags) async -> Int32 {
        guard let task = flags.value("task"), !task.isEmpty else {
            err("missing --task")
            return 2
        }
        var cfg: Config
        do {
            cfg = try Config.load(path: flags.value("config"))
            try cfg.validate()
        } catch {
            err("config error: \(error)")
            return 1
        }

        let modeName = flags.value("mode") ?? cfg.input.mode
        guard modeName == "dry_run" || modeName == "drive" else {
            err("unknown mode: \(modeName)")
            return 2
        }
        if modeName == "drive" && !flags.has("yes") {
            err("drive mode injects real input; pass --yes to confirm")
            return 2
        }
        cfg.input.mode = modeName

        let clock = SessionClock()
        let session = SessionState(id: SessionState.newID(), task: task)

        let capturer = ScreenCapturer(config: cfg, clock: clock)
        let elements = AXElementSource(options: cfg.ax)
        let runner = MacActionRunner(config: cfg, clock: clock, ax: elements,
                                     mode: modeName == "drive" ? .drive : .dryRun)
        runner.onShow = { action, box in
            guard let box else { return }
            log("point \(Int(box.midX)),\(Int(box.midY)) \(action.verb.rawValue)")
        }

        let transport: ModelTransport
        let client: ModelClient?
        do {
            let c = try ModelClient(config: cfg)
            client = c
            transport = c
        } catch {
            err("transport error: \(error)")
            return 1
        }

        let recorder: Recorder
        do {
            recorder = try JSONLRecorder(root: cfg.log.dir, session: session.id)
        } catch {
            err("cannot open log dir: \(error)")
            return 1
        }

        let confirmer: Confirmer = flags.has("yes") ? AlwaysAllowConfirmer() : TerminalConfirmer()
        let loop = Loop(deps: .init(config: cfg, clock: clock, source: capturer, elements: elements,
                                    transport: transport, runner: runner, confirmer: confirmer,
                                    recorder: recorder, caps: Set(Verb.allCases),
                                    knownApps: Apps.known))
        loop.onEvent = { log($0) }

        do {
            try await capturer.start()
        } catch {
            err("capture failed: \(error)")
            err("run `gamma-skydive doctor` and grant Screen Recording")
            return 1
        }

        let tap = UserInputTap(clock: clock, tolerance: cfg.gate.pointerTolerance)
        tap.agentBusy = { session.status == .running || session.status == .waitingConfirm }
        tap.onInterrupt = {
            session.pause(.userInput, at: clock.now())
            log("paused: user input (press esc again after 1 s to resume)")
        }
        tap.onKill = {
            session.stop()
            loop.stop()
            log("stopped: kill switch")
        }
        tap.onEscape = {
            if session.status == .paused {
                if session.canResume(now: clock.now(), hold: 1.0) {
                    session.resume()
                    log("resumed: press esc twice to stop")
                } else {
                    log("esc: paused, wait 1 s then press esc again to resume")
                }
            } else {
                log("esc: press again to stop")
            }
        }
        if !tap.start() { log("input tap unavailable, manual stop only") }

        SignalHub.shared.install {
            session.stop()
            loop.stop()
            log("stopped: signal")
        }

        log("session \(session.id) mode \(modeName) task \(task)")
        let result = await loop.run(task: task, session: session)

        tap.stop()
        capturer.stop()
        runner.releaseHeld()
        client?.cancel()
        log("outcome \(result.outcome.rawValue) steps \(result.steps) reason \(result.reason)")
        return result.outcome == .done ? 0 : 1
    }

    static func bench(_ flags: Flags) async -> Int32 {
        let allowed: Set<String> = ["manifest", "arena", "runs", "case", "json", "config", "mode", "yes"]
        if let unknown = flags.keys.first(where: { !allowed.contains($0) }) {
            err("unknown option: --\(unknown)")
            return 2
        }
        guard let manifest = flags.value("manifest"), !manifest.isEmpty else {
            err("missing --manifest")
            return 2
        }
        let arena = flags.has("arena")
        let defaultRuns = arena ? "1" : "3"
        let runs = max(1, Int(flags.value("runs") ?? defaultRuns) ?? Int(defaultRuns)!)
        if arena {
            return await ArenaBenchRunner.execute(
                manifest: manifest, runs: runs, only: flags.value("case"),
                configPath: flags.value("config"), json: flags.has("json"),
                mode: flags.value("mode"), yes: flags.has("yes"))
        }
        return await BenchRunner.execute(manifest: manifest, runs: runs, only: flags.value("case"),
                                         configPath: flags.value("config"), json: flags.has("json"))
    }

    static func replay(_ flags: Flags) -> Int32 {
        guard let name = flags.positional.first else {
            err("usage: gamma-skydive replay <session> [--config PATH]")
            return 2
        }
        do {
            let cfg = try Config.load(path: flags.value("config"))
            let records = try JSONLRecorder.replay(root: cfg.log.dir, session: name)
            guard !records.isEmpty else {
                err("no steps recorded in \(name)")
                return 1
            }
            for r in records {
                print("step \(r.step)  frame \(r.frame.id) #\(r.frame.seq) \(r.frame.hash)")
                print("  model  \(r.model.isEmpty ? "-" : r.model)")
                for line in r.raw.split(separator: "\n") { print("  act    \(line)") }
                for a in r.results {
                    print("  result \(a.status) \(a.via) \(a.ms) ms \(a.error ?? "")")
                }
            }
            return 0
        } catch {
            err("replay failed: \(error)")
            return 1
        }
    }

    static func brief(_ body: String) -> String {
        let line = body.split(separator: "\n").first.map(String.init) ?? body
        return String(line.prefix(200))
    }

    static func err(_ line: String) {
        FileHandle.standardError.write(Data(("error: " + line + "\n").utf8))
    }
}

func log(_ line: String) {
    let ts = String(format: "%.3f", Date().timeIntervalSince1970)
    FileHandle.standardError.write(Data(("[\(ts)] " + line + "\n").utf8))
}

struct TerminalConfirmer: Confirmer {
    func confirm(_ prompt: String) async -> Bool {
        FileHandle.standardError.write(Data("confirm? \(prompt) [y/N] ".utf8))
        guard let answer = readLine() else { return false }
        return answer.lowercased().hasPrefix("y")
    }
}

final class SignalHub {
    static let shared = SignalHub()
    private var sources: [DispatchSourceSignal] = []

    func install(_ handler: @escaping () -> Void) {
        for sig in [SIGINT, SIGTERM] {
            signal(sig, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: sig, queue: .global())
            source.setEventHandler(handler: handler)
            source.resume()
            sources.append(source)
        }
    }
}

struct Flags {
    private(set) var positional: [String] = []
    private var values: [String: String] = [:]
    private var flags: Set<String> = []

    init(_ args: ArraySlice<String>) {
        let list = Array(args)
        var i = 0
        while i < list.count {
            let arg = list[i]
            guard arg.hasPrefix("--") else {
                positional.append(arg)
                i += 1
                continue
            }
            let key = String(arg.dropFirst(2))
            if let eq = key.firstIndex(of: "=") {
                values[String(key[..<eq])] = String(key[key.index(after: eq)...])
                i += 1
            } else if i + 1 < list.count, !list[i + 1].hasPrefix("--") {
                values[key] = list[i + 1]
                i += 2
            } else {
                flags.insert(key)
                i += 1
            }
        }
    }

    var keys: [String] { Array(values.keys) + Array(flags) }
    func value(_ key: String) -> String? { values[key] }
    func has(_ key: String) -> Bool { flags.contains(key) }
}
