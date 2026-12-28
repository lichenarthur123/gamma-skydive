import Foundation
import GammaSkydiveCore

func configChecks() {
    let c = Config()
    check.expectEqual(c.capture.maxFPS, 4, "max_fps")
    check.expectEqual(c.capture.changeThreshold, 6, "change_threshold")
    check.expectEqual(c.capture.heartbeatS, 1, "heartbeat_s")
    check.expectEqual(c.capture.ringSize, 64, "ring_size")
    check.expectEqual(c.capture.maxEdge, 1280, "max_edge")
    check.expectEqual(c.capture.settleQuietMS, 250, "settle_quiet_ms")
    check.expectEqual(c.capture.settleMaxMS, 1500, "settle_max_ms")
    check.expectEqual(c.image.format, "jpeg", "image format")
    check.expectEqual(c.image.quality, 70, "image quality")
    check.expectEqual(c.ax.maxElements, 120, "max_elements")
    check.expectEqual(c.ax.maxNodes, 4000, "max_nodes")
    check.expectEqual(c.ax.budgetMS, 800, "budget_ms")
    check.expectEqual(c.ax.noControlsTTLMS, 5000, "no_controls_ttl_ms")
    check.expectEqual(c.input.mode, "dry_run", "input mode")
    check.expectEqual(c.input.axTypeSettleMS, 200, "ax settle")
    check.expectEqual(c.input.clickHoverMS, 0, "click hover")
    check.expectEqual(c.input.clickHoldMS, 0, "click hold")
    check.expectEqual(c.gate.staleMS, 1500, "stale_ms")
    check.expectEqual(c.gate.pointerTolerance, "standard", "pointer tolerance")
    check.expectEqual(c.gate.maxClicksPerSec, 4, "clicks per sec")
    check.expectEqual(c.transport.endpoint, "local", "default endpoint")
    check.expectEqual(c.transport.baseURL, "http://10.10.10.1:8080", "base url")
    check.expectEqual(c.transport.cloud.baseURL,
                      "https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1",
                      "cloud default base url")
    check.expectEqual(c.transport.cloud.model, "qwen4-35b-a3b", "cloud default model")
    check.expectEqual(c.transport.timeoutMS, 30000, "timeout")
    check.expectEqual(c.transport.retries, 3, "retries")
    check.expectEqual(c.prompt.temperature, 0.1, "prompt temperature")
    check.expectEqual(c.prompt.topP, 0.9, "prompt top_p")
    check.expectEqual(c.prompt.maxTokens, 512, "prompt max_tokens")
    check.expectEqual(c.prompt.maxElements, 120, "prompt max_elements")
    check.expectEqual(c.prompt.historyLimit, 8, "prompt history_limit")
    check.expectEqual(c.prompt.verifyMaxTokens, 64, "prompt verify_max_tokens")
    check.expectEqual(c.prompt.coordinateGrid, false, "prompt coordinate_grid default off")
    check.expectEqual(c.prompt.coordinateGridInterval, 100, "prompt coordinate_grid_interval default")
    check.expectEqual(c.prompt.thinking, false, "prompt thinking default off")
    check.expectEqual(c.loop.maxSteps, 40, "max steps")
    check.expectEqual(c.loop.maxActionsPerStep, 3, "max actions")
    check.expect(c.loop.verifyBeforeDone, "verify before done")
    check.expectEqual(c.loop.driftCompensation, false, "drift compensation default off")
    check.expectEqual(c.loop.driftCompensationMaxPx, 400, "drift compensation max px default")
    check.expectEqual(c.log.dir, "~/.gamma-skydive/sessions", "log dir")
    check.expectEqual(c.log.retainDays, 7, "retain days")
    check.expectNoThrow(try c.validate(), "defaults validate")

    let partial = Data(#"{"capture":{"max_fps":2},"input":{"mode":"drive"}}"#.utf8)
    if let parsed = try? Config.decode(partial) {
        check.expectEqual(parsed.capture.maxFPS, 2, "override fps")
        check.expectEqual(parsed.capture.maxEdge, 1280, "default kept")
        check.expectEqual(parsed.input.mode, "drive", "override mode")
        check.expectEqual(parsed.image.quality, 70, "default quality")
    } else {
        check.expect(false, "partial config rejected")
    }

    if let error = check.expectThrows("unknown section", { try Config.decode(Data(#"{"telemetry":{}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.unknownKey("telemetry"), "unknown section error")
    }
    if let error = check.expectThrows("unknown key", { try Config.decode(Data(#"{"capture":{"fps":4}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.unknownKey("capture.fps"), "unknown key error")
    }
    if let error = check.expectThrows("invalid value", { try Config.decode(Data(#"{"capture":{"max_fps":20}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("capture.max_fps"), "invalid max_fps")
    }
    if let error = check.expectThrows("invalid mode", { try Config.decode(Data(#"{"input":{"mode":"background"}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("input.mode"), "invalid mode")
    }
    if let error = check.expectThrows("invalid hover", { try Config.decode(Data(#"{"input":{"click_hover_ms":5000}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("input.click_hover_ms"),
                          "invalid hover")
    }
    if let error = check.expectThrows("invalid ttl", { try Config.decode(Data(#"{"ax":{"no_controls_ttl_ms":-1}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("ax.no_controls_ttl_ms"),
                          "invalid ttl")
    }
    _ = check.expectThrows("missing explicit file", { try Config.load(path: "/nonexistent/gamma-skydive/config.json") })
    check.expectNoThrow(try Config.load(path: nil), "implicit load")
    _ = check.expectThrows("array top level", { try Config.decode(Data("[]".utf8)) })

    let overrides = Data(#"{"gate":{"confirm":{"drag":false}}}"#.utf8)
    if let parsed = try? Config.decode(overrides) {
        check.expectEqual(parsed.gate.confirm["drag"], false, "confirm override")
    } else {
        check.expect(false, "confirm override rejected")
    }

    let promptOverride = Data(#"{"prompt":{"temperature":0,"max_elements":40,"history_limit":4},"transport":{"retries":5}}"#.utf8)
    if let parsed = try? Config.decode(promptOverride) {
        check.expectEqual(parsed.prompt.temperature, 0, "prompt override temperature")
        check.expectEqual(parsed.prompt.maxElements, 40, "prompt override max_elements")
        check.expectEqual(parsed.prompt.historyLimit, 4, "prompt override history_limit")
        check.expectEqual(parsed.prompt.maxTokens, 512, "prompt default kept")
        check.expectEqual(parsed.transport.retries, 5, "retries override")
    } else {
        check.expect(false, "prompt override rejected")
    }
    if let error = check.expectThrows("invalid prompt temperature",
                                      { try Config.decode(Data(#"{"prompt":{"temperature":3}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("prompt.temperature"),
                          "invalid prompt temperature error")
    }
    if let parsed = try? Config.decode(Data(#"{"prompt":{"max_tokens":2048}}"#.utf8)) {
        check.expectEqual(parsed.prompt.maxTokens, 2048, "prompt max_tokens 2048 accepted")
        check.expectNoThrow(try parsed.validate(), "prompt max_tokens 2048 validates")
    } else {
        check.expect(false, "prompt max_tokens 2048 rejected")
    }
    if let parsed = try? Config.decode(Data(#"{"prompt":{"max_tokens":4096}}"#.utf8)) {
        check.expectEqual(parsed.prompt.maxTokens, 4096, "prompt max_tokens 4096 accepted")
    } else {
        check.expect(false, "prompt max_tokens 4096 rejected")
    }
    if let error = check.expectThrows("invalid prompt max_tokens low",
                                      { try Config.decode(Data(#"{"prompt":{"max_tokens":0}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("prompt.max_tokens"),
                          "invalid prompt max_tokens low error")
    }
    if let error = check.expectThrows("invalid prompt max_tokens high",
                                      { try Config.decode(Data(#"{"prompt":{"max_tokens":9000}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("prompt.max_tokens"),
                          "invalid prompt max_tokens high error")
    }
    if let error = check.expectThrows("invalid prompt history_limit",
                                      { try Config.decode(Data(#"{"prompt":{"history_limit":0}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("prompt.history_limit"),
                          "invalid prompt history_limit error")
    }
    if let error = check.expectThrows("unknown prompt key",
                                      { try Config.decode(Data(#"{"prompt":{"temperature":0.2,"bogus":1}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.unknownKey("prompt.bogus"),
                          "unknown prompt key error")
    }
    if let error = check.expectThrows("invalid prompt top_p",
                                      { try Config.decode(Data(#"{"prompt":{"top_p":1.5}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("prompt.top_p"),
                          "invalid prompt top_p error")
    }
    if let parsed = try? Config.decode(Data(#"{"prompt":{"coordinate_grid":true}}"#.utf8)) {
        check.expectEqual(parsed.prompt.coordinateGrid, true, "prompt coordinate_grid override")
        check.expectEqual(parsed.prompt.temperature, 0.1, "coordinate_grid keeps defaults")
    } else {
        check.expect(false, "coordinate_grid config rejected")
    }
    if let error = check.expectThrows("invalid prompt coordinate_grid",
                                      { try Config.decode(Data(#"{"prompt":{"coordinate_grid":"yes"}}"#.utf8)) }) {
        check.expect(error is ConfigError, "invalid prompt coordinate_grid error")
    }
    if let parsed = try? Config.decode(Data(
        #"{"prompt":{"coordinate_grid":true,"coordinate_grid_interval":50,"thinking":true}}"#.utf8))
    {
        check.expectEqual(parsed.prompt.coordinateGridInterval, 50, "prompt coordinate_grid_interval override")
        check.expectEqual(parsed.prompt.thinking, true, "prompt thinking override")
        check.expectEqual(parsed.prompt.maxTokens, 512, "grid interval keeps prompt defaults")
    } else {
        check.expect(false, "coordinate_grid_interval config rejected")
    }
    if let parsed = try? Config.decode(Data(#"{"prompt":{}}"#.utf8)) {
        check.expectEqual(parsed.prompt.coordinateGridInterval, 100, "prompt coordinate_grid_interval default kept")
        check.expectEqual(parsed.prompt.thinking, false, "prompt thinking default kept")
    } else {
        check.expect(false, "empty prompt config rejected")
    }
    if let error = check.expectThrows("invalid prompt coordinate_grid_interval low",
                                      { try Config.decode(Data(#"{"prompt":{"coordinate_grid_interval":5}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError,
                          ConfigError.invalidValue("prompt.coordinate_grid_interval"),
                          "invalid prompt coordinate_grid_interval low error")
    }
    if let error = check.expectThrows("invalid prompt coordinate_grid_interval high",
                                      { try Config.decode(Data(#"{"prompt":{"coordinate_grid_interval":500}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError,
                          ConfigError.invalidValue("prompt.coordinate_grid_interval"),
                          "invalid prompt coordinate_grid_interval high error")
    }
    if let error = check.expectThrows("invalid prompt thinking",
                                      { try Config.decode(Data(#"{"prompt":{"thinking":"yes"}}"#.utf8)) }) {
        check.expect(error is ConfigError, "invalid prompt thinking error")
    }

    if let parsed = try? Config.decode(Data(
        #"{"loop":{"drift_compensation":true,"drift_compensation_max_px":120}}"#.utf8))
    {
        check.expectEqual(parsed.loop.driftCompensation, true, "drift compensation override")
        check.expectEqual(parsed.loop.driftCompensationMaxPx, 120, "drift max px override")
        check.expectEqual(parsed.loop.maxSteps, 40, "drift keeps loop defaults")
    } else {
        check.expect(false, "drift compensation config rejected")
    }
    if let error = check.expectThrows("invalid drift max px",
                                      { try Config.decode(Data(#"{"loop":{"drift_compensation_max_px":2000}}"#.utf8)) })
    {
        check.expectEqual(error as? ConfigError,
                          ConfigError.invalidValue("loop.drift_compensation_max_px"),
                          "invalid drift max px error")
    }
    if let error = check.expectThrows("invalid drift bool",
                                      { try Config.decode(Data(#"{"loop":{"drift_compensation":"yes"}}"#.utf8)) }) {
        check.expect(error is ConfigError, "invalid drift bool error")
    }
    if let error = check.expectThrows("unknown loop key",
                                      { try Config.decode(Data(#"{"loop":{"drift":true}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.unknownKey("loop.drift"),
                          "unknown loop key error")
    }

    let cloudJSON = Data(#"""
    {"transport":{"endpoint":"cloud","cloud":{"base_url":"https://example.test/compatible-mode/v1/","model":"custom-model"}}}
    """#.utf8)
    if let cloud = try? Config.decode(cloudJSON) {
        check.expectEqual(cloud.transport.endpoint, "cloud", "cloud endpoint decode")
        check.expectEqual(cloud.transport.cloud.baseURL, "https://example.test/compatible-mode/v1/",
                          "cloud base_url decode")
        check.expectEqual(cloud.transport.cloud.model, "custom-model", "cloud model decode")
        check.expectEqual(cloud.transport.baseURL, "http://10.10.10.1:8080", "local base_url kept")
    } else {
        check.expect(false, "cloud config rejected")
    }
    if let error = check.expectThrows("unknown cloud key",
                                      { try Config.decode(Data(#"{"transport":{"cloud":{"region":"x"}}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.unknownKey("transport.cloud.region"),
                          "unknown cloud key error")
    }
    if let error = check.expectThrows("invalid endpoint",
                                      { try Config.decode(Data(#"{"transport":{"endpoint":"remote"}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("transport.endpoint"),
                          "invalid endpoint error")
    }
    if let error = check.expectThrows("invalid cloud url",
                                      { try Config.decode(Data(#"{"transport":{"cloud":{"base_url":"ftp://example.test/v1"}}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("transport.cloud.base_url"),
                          "invalid cloud url error")
    }
    if let error = check.expectThrows("malformed cloud url",
                                      { try Config.decode(Data(#"{"transport":{"cloud":{"base_url":"not a url"}}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("transport.cloud.base_url"),
                          "malformed cloud url error")
    }
    if let error = check.expectThrows("empty cloud model",
                                      { try Config.decode(Data(#"{"transport":{"cloud":{"model":"  "}}}"#.utf8)) }) {
        check.expectEqual(error as? ConfigError, ConfigError.invalidValue("transport.cloud.model"),
                          "empty cloud model error")
    }

    let localEnv = ["GAMMA_SKYDIVE_TOKEN": "tok"]
    if let endpoint = try? c.resolveEndpoint(environment: localEnv) {
        check.expectEqual(endpoint.kind, .local, "local kind")
        check.expect(endpoint.providesHealthProbes, "local health probes")
        check.expectEqual(endpoint.authorizationHeaderValue(), "Bearer tok", "local auth header")
        check.expectEqual(endpoint.model, nil, "local model omitted")
        check.expectEqual((try? endpoint.chatCompletionsURL())?.absoluteString,
                          "http://10.10.10.1:8080/v1/chat/completions", "local chat url unchanged")
        check.expectEqual((try? endpoint.probeURL(path: "/healthz"))?.absoluteString,
                          "http://10.10.10.1:8080/healthz", "local healthz url unchanged")
        check.expectEqual((try? endpoint.probeURL(path: "/readyz"))?.absoluteString,
                          "http://10.10.10.1:8080/readyz", "local readyz url unchanged")
        let prepared = endpoint.prepare(ChatRequest(messages: [.user(text: "hi")], stream: true))
        check.expectNil(prepared.model, "local request model nil")
        if let data = try? JSONEncoder().encode(prepared),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            check.expectNil(object["model"], "local request body omits model")
            check.expect(object["messages"] != nil, "local request body keeps messages")
        } else {
            check.expect(false, "local request not JSON encodable")
        }
    } else {
        check.expect(false, "local endpoint resolution failed")
    }
    if let endpoint = try? c.resolveEndpoint(environment: [:]) {
        check.expectNil(endpoint.authorizationHeaderValue(), "local missing token no auth header")
    } else {
        check.expect(false, "local endpoint without token failed")
    }

    if let cloud = try? Config.decode(cloudJSON),
       let endpoint = try? cloud.resolveEndpoint(environment: ["GAMMA_SKYDIVE_CLOUD_API_KEY": "k"])
    {
        check.expectEqual(endpoint.kind, .cloud, "cloud kind")
        check.expectEqual(endpoint.baseURL, "https://example.test/compatible-mode/v1", "cloud base trimmed")
        check.expectEqual(endpoint.model, "custom-model", "cloud endpoint model")
        check.expectEqual(endpoint.authorizationHeaderValue(), "Bearer k", "cloud auth header")
        check.expect(!endpoint.providesHealthProbes, "cloud has no health probes")
        check.expectEqual((try? endpoint.chatCompletionsURL())?.absoluteString,
                          "https://example.test/compatible-mode/v1/chat/completions",
                          "cloud chat url trailing slash")
        _ = check.expectThrows("cloud probe url rejected",
                           { try endpoint.probeURL(path: "/healthz") })
        let prepared = endpoint.prepare(ChatRequest(messages: [.user(text: "hi")], stream: true,
                                                    guidedGrammar: "root ::= \"ok\""))
        check.expectEqual(prepared.model, "custom-model", "cloud request model set")
        if let data = try? JSONEncoder().encode(prepared),
           let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            check.expectEqual(object["model"] as? String, "custom-model", "cloud request body has model")
            check.expectEqual(object["guided_grammar"] as? String, "root ::= \"ok\"",
                              "cloud request body keeps guided_grammar")
            check.expectEqual(object["stream"] as? Bool, true, "cloud request body keeps stream")
        } else {
            check.expect(false, "cloud request not JSON encodable")
        }
    } else {
        check.expect(false, "cloud endpoint resolution failed")
    }

    var defaultCloud = Config()
    defaultCloud.transport.endpoint = "cloud"
    check.expectEqual((try? defaultCloud.resolveEndpoint(environment: ["GAMMA_SKYDIVE_CLOUD_API_KEY": "k"])
        .chatCompletionsURL())?.absoluteString,
                      "https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1/chat/completions",
                      "cloud default url")
    if let error = check.expectThrows("cloud missing key",
                                      { try cloudConfigOrEmpty.resolveEndpoint(environment: [:]) })
    {
        check.expectEqual(error as? EndpointResolutionError,
                          EndpointResolutionError.missingCloudAPIKey("GAMMA_SKYDIVE_CLOUD_API_KEY"),
                          "cloud missing key error")
    }
    if let error = check.expectThrows("cloud empty key",
                                      { try cloudConfigOrEmpty.resolveEndpoint(
                                          environment: ["GAMMA_SKYDIVE_CLOUD_API_KEY": "  "]) })
    {
        check.expectEqual(error as? EndpointResolutionError,
                          EndpointResolutionError.missingCloudAPIKey("GAMMA_SKYDIVE_CLOUD_API_KEY"),
                          "cloud empty key error")
    }
    if let endpoint = try? cloudConfigOrEmpty.resolveEndpoint(
        environment: ["GAMMA_SKYDIVE_CLOUD_API_KEY": "  "], requireCloudAPIKey: false)
    {
        check.expectNil(endpoint.token, "cloud missing key allowed for config check")
    } else {
        check.expect(false, "cloud optional key resolution failed")
    }
}

private var cloudConfigOrEmpty: Config {
    var cfg = Config()
    cfg.transport.endpoint = "cloud"
    return cfg
}

private extension Checks {
    func expectNoThrow<T>(_ body: @autoclosure () throws -> T, _ what: @autoclosure () -> String,
                          file: String = #fileID, line: Int = #line)
    {
        do {
            _ = try body()
            expect(true, "", file: file, line: line)
        } catch {
            expect(false, "\(what()): unexpected error \(error)", file: file, line: line)
        }
    }
}
