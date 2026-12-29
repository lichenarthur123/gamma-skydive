import Foundation

public enum ConfigError: Error, CustomStringConvertible, Equatable {
    case unreadable(String)
    case invalidJSON(String)
    case unknownKey(String)
    case invalidValue(String)

    public var description: String {
        switch self {
        case .unreadable(let p): return "cannot read config: \(p)"
        case .invalidJSON(let m): return "config is not valid JSON: \(m)"
        case .unknownKey(let k): return "unknown config key: \(k)"
        case .invalidValue(let m): return "invalid config value: \(m)"
        }
    }
}

/// Client configuration, keys per `docs/client-skeleton.md` §10.
public struct Config: Codable, Equatable, Sendable {
    public struct Capture: Codable, Equatable, Sendable {
        public var maxFPS: Double = 4
        public var changeThreshold: Int = 6
        public var heartbeatS: Double = 1
        public var ringSize: Int = 64
        public var maxEdge: Int = 1280
        public var settleQuietMS: Int = 250
        public var settleMaxMS: Int = 1500

        public init() {}

        enum CodingKeys: String, CodingKey {
            case maxFPS = "max_fps"
            case changeThreshold = "change_threshold"
            case heartbeatS = "heartbeat_s"
            case ringSize = "ring_size"
            case maxEdge = "max_edge"
            case settleQuietMS = "settle_quiet_ms"
            case settleMaxMS = "settle_max_ms"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Capture()
            maxFPS = try d.decodeIfPresent(Double.self, forKey: .maxFPS) ?? def.maxFPS
            changeThreshold = try d.decodeIfPresent(Int.self, forKey: .changeThreshold) ?? def.changeThreshold
            heartbeatS = try d.decodeIfPresent(Double.self, forKey: .heartbeatS) ?? def.heartbeatS
            ringSize = try d.decodeIfPresent(Int.self, forKey: .ringSize) ?? def.ringSize
            maxEdge = try d.decodeIfPresent(Int.self, forKey: .maxEdge) ?? def.maxEdge
            settleQuietMS = try d.decodeIfPresent(Int.self, forKey: .settleQuietMS) ?? def.settleQuietMS
            settleMaxMS = try d.decodeIfPresent(Int.self, forKey: .settleMaxMS) ?? def.settleMaxMS
        }
    }

    public struct Image: Codable, Equatable, Sendable {
        public var format: String = "jpeg"
        public var quality: Int = 70

        public init() {}

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Image()
            format = try d.decodeIfPresent(String.self, forKey: .format) ?? def.format
            quality = try d.decodeIfPresent(Int.self, forKey: .quality) ?? def.quality
        }

        enum CodingKeys: String, CodingKey { case format, quality }
    }

    public struct AX: Codable, Equatable, Sendable {
        public var maxElements: Int = 120
        public var maxNodes: Int = 4000
        public var budgetMS: Int = 800
        public var includeOffscreen: Bool = false
        public var noControlsTTLMS: Int = 5000

        public init() {}

        enum CodingKeys: String, CodingKey {
            case maxElements = "max_elements"
            case maxNodes = "max_nodes"
            case budgetMS = "budget_ms"
            case includeOffscreen = "include_offscreen"
            case noControlsTTLMS = "no_controls_ttl_ms"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = AX()
            maxElements = try d.decodeIfPresent(Int.self, forKey: .maxElements) ?? def.maxElements
            maxNodes = try d.decodeIfPresent(Int.self, forKey: .maxNodes) ?? def.maxNodes
            budgetMS = try d.decodeIfPresent(Int.self, forKey: .budgetMS) ?? def.budgetMS
            includeOffscreen = try d.decodeIfPresent(Bool.self, forKey: .includeOffscreen) ?? def.includeOffscreen
            noControlsTTLMS = try d.decodeIfPresent(Int.self, forKey: .noControlsTTLMS) ?? def.noControlsTTLMS
        }
    }

    public struct Input: Codable, Equatable, Sendable {
        public var mode: String = "dry_run"
        public var axFirst: Bool = true
        public var axTypeSettleMS: Int = 200
        public var clickHoverMS: Int = 0
        public var clickHoldMS: Int = 0

        public init() {}

        enum CodingKeys: String, CodingKey {
            case mode
            case axFirst = "ax_first"
            case axTypeSettleMS = "ax_type_settle_ms"
            case clickHoverMS = "click_hover_ms"
            case clickHoldMS = "click_hold_ms"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Input()
            mode = try d.decodeIfPresent(String.self, forKey: .mode) ?? def.mode
            axFirst = try d.decodeIfPresent(Bool.self, forKey: .axFirst) ?? def.axFirst
            axTypeSettleMS = try d.decodeIfPresent(Int.self, forKey: .axTypeSettleMS) ?? def.axTypeSettleMS
            clickHoverMS = try d.decodeIfPresent(Int.self, forKey: .clickHoverMS) ?? def.clickHoverMS
            clickHoldMS = try d.decodeIfPresent(Int.self, forKey: .clickHoldMS) ?? def.clickHoldMS
        }
    }

    public struct Gate: Codable, Equatable, Sendable {
        public var staleMS: Int = 1500
        public var pointerTolerance: String = "standard"
        public var confirm: [String: Bool] = [:]
        public var maxClicksPerSec: Int = 4

        public init() {}

        enum CodingKeys: String, CodingKey {
            case staleMS = "stale_ms"
            case pointerTolerance = "pointer_tolerance"
            case confirm
            case maxClicksPerSec = "max_clicks_per_sec"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Gate()
            staleMS = try d.decodeIfPresent(Int.self, forKey: .staleMS) ?? def.staleMS
            pointerTolerance = try d.decodeIfPresent(String.self, forKey: .pointerTolerance) ?? def.pointerTolerance
            confirm = try d.decodeIfPresent([String: Bool].self, forKey: .confirm) ?? def.confirm
            maxClicksPerSec = try d.decodeIfPresent(Int.self, forKey: .maxClicksPerSec) ?? def.maxClicksPerSec
        }
    }

    public struct Redact: Codable, Equatable, Sendable {
        public var apps: [String] = []

        public init() {}

        enum CodingKeys: String, CodingKey { case apps }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            apps = try d.decodeIfPresent([String].self, forKey: .apps) ?? []
        }
    }

    public struct Transport: Codable, Equatable, Sendable {
        public struct Cloud: Codable, Equatable, Sendable {
            public var baseURL: String = "https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1"
            public var model: String = "qwen4-35b-a3b"

            public init() {}

            enum CodingKeys: String, CodingKey {
                case baseURL = "base_url"
                case model
            }

            public init(from decoder: Decoder) throws {
                let d = try decoder.container(keyedBy: CodingKeys.self)
                let def = Cloud()
                baseURL = try d.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
                model = try d.decodeIfPresent(String.self, forKey: .model) ?? def.model
            }
        }

        public var endpoint: String = "local"
        public var baseURL: String = "http://10.10.10.1:8080"
        public var cloud = Cloud()
        public var connectMS: Int = 2000
        public var firstByteMS: Int = 8000
        public var timeoutMS: Int = 30000
        public var retries: Int = 3

        public init() {}

        enum CodingKeys: String, CodingKey {
            case endpoint
            case baseURL = "base_url"
            case cloud
            case connectMS = "connect_ms"
            case firstByteMS = "first_byte_ms"
            case timeoutMS = "timeout_ms"
            case retries
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Transport()
            endpoint = try d.decodeIfPresent(String.self, forKey: .endpoint) ?? def.endpoint
            baseURL = try d.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
            cloud = try d.decodeIfPresent(Cloud.self, forKey: .cloud) ?? def.cloud
            connectMS = try d.decodeIfPresent(Int.self, forKey: .connectMS) ?? def.connectMS
            firstByteMS = try d.decodeIfPresent(Int.self, forKey: .firstByteMS) ?? def.firstByteMS
            timeoutMS = try d.decodeIfPresent(Int.self, forKey: .timeoutMS) ?? def.timeoutMS
            retries = try d.decodeIfPresent(Int.self, forKey: .retries) ?? def.retries
        }
    }

    public struct Prompt: Codable, Equatable, Sendable {
        public var temperature: Double = 0.1
        public var topP: Double = 0.9
        public var maxTokens: Int = 512
        public var maxElements: Int = 120
        public var historyLimit: Int = 8
        public var verifyMaxTokens: Int = 64
        public var coordinateGrid: Bool = false
        public var coordinateGridInterval: Int = 100
        public var thinking: Bool = false

        public init() {}

        enum CodingKeys: String, CodingKey {
            case temperature
            case topP = "top_p"
            case maxTokens = "max_tokens"
            case maxElements = "max_elements"
            case historyLimit = "history_limit"
            case verifyMaxTokens = "verify_max_tokens"
            case coordinateGrid = "coordinate_grid"
            case coordinateGridInterval = "coordinate_grid_interval"
            case thinking
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Prompt()
            temperature = try d.decodeIfPresent(Double.self, forKey: .temperature) ?? def.temperature
            topP = try d.decodeIfPresent(Double.self, forKey: .topP) ?? def.topP
            maxTokens = try d.decodeIfPresent(Int.self, forKey: .maxTokens) ?? def.maxTokens
            maxElements = try d.decodeIfPresent(Int.self, forKey: .maxElements) ?? def.maxElements
            historyLimit = try d.decodeIfPresent(Int.self, forKey: .historyLimit) ?? def.historyLimit
            verifyMaxTokens = try d.decodeIfPresent(Int.self, forKey: .verifyMaxTokens) ?? def.verifyMaxTokens
            coordinateGrid = try d.decodeIfPresent(Bool.self, forKey: .coordinateGrid) ?? def.coordinateGrid
            coordinateGridInterval = try d.decodeIfPresent(Int.self, forKey: .coordinateGridInterval)
                ?? def.coordinateGridInterval
            thinking = try d.decodeIfPresent(Bool.self, forKey: .thinking) ?? def.thinking
        }
    }

    public struct Loop: Codable, Equatable, Sendable {
        public var maxSteps: Int = 40
        public var maxActionsPerStep: Int = 3
        public var noProgressLimit: Int = 3
        public var verifyBeforeDone: Bool = true
        public var driftCompensation: Bool = false
        public var driftCompensationMaxPx: Int = 400
        public var coordinateRefinement: Bool = false
        public var coordinateRefinementRadius: Int = 240
        public var frameDiffObservation: Bool = false

        public init() {}

        enum CodingKeys: String, CodingKey {
            case maxSteps = "max_steps"
            case maxActionsPerStep = "max_actions_per_step"
            case noProgressLimit = "no_progress_limit"
            case verifyBeforeDone = "verify_before_done"
            case driftCompensation = "drift_compensation"
            case driftCompensationMaxPx = "drift_compensation_max_px"
            case coordinateRefinement = "coordinate_refinement"
            case coordinateRefinementRadius = "coordinate_refinement_radius"
            case frameDiffObservation = "frame_diff_observation"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Loop()
            maxSteps = try d.decodeIfPresent(Int.self, forKey: .maxSteps) ?? def.maxSteps
            maxActionsPerStep = try d.decodeIfPresent(Int.self, forKey: .maxActionsPerStep) ?? def.maxActionsPerStep
            noProgressLimit = try d.decodeIfPresent(Int.self, forKey: .noProgressLimit) ?? def.noProgressLimit
            verifyBeforeDone = try d.decodeIfPresent(Bool.self, forKey: .verifyBeforeDone) ?? def.verifyBeforeDone
            driftCompensation = try d.decodeIfPresent(Bool.self, forKey: .driftCompensation) ?? def.driftCompensation
            driftCompensationMaxPx = try d.decodeIfPresent(Int.self, forKey: .driftCompensationMaxPx)
                ?? def.driftCompensationMaxPx
            coordinateRefinement = try d.decodeIfPresent(Bool.self, forKey: .coordinateRefinement)
                ?? def.coordinateRefinement
            coordinateRefinementRadius = try d.decodeIfPresent(Int.self, forKey: .coordinateRefinementRadius)
                ?? def.coordinateRefinementRadius
            frameDiffObservation = try d.decodeIfPresent(Bool.self, forKey: .frameDiffObservation)
                ?? def.frameDiffObservation
        }
    }

    public struct Log: Codable, Equatable, Sendable {
        public var dir: String = "~/.gamma-skydive/sessions"
        public var retainDays: Int = 7

        public init() {}

        enum CodingKeys: String, CodingKey {
            case dir
            case retainDays = "retain_days"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Log()
            dir = try d.decodeIfPresent(String.self, forKey: .dir) ?? def.dir
            retainDays = try d.decodeIfPresent(Int.self, forKey: .retainDays) ?? def.retainDays
        }
    }

    public var capture = Capture()
    public var image = Image()
    public var ax = AX()
    public var input = Input()
    public var gate = Gate()
    public var redact = Redact()
    public var transport = Transport()
    public var prompt = Prompt()
    public var loop = Loop()
    public var log = Log()

    public init() {}

    enum CodingKeys: String, CodingKey {
        case capture, image, ax, input, gate, redact, transport, prompt, loop, log
    }

    public init(from decoder: Decoder) throws {
        let d = try decoder.container(keyedBy: CodingKeys.self)
        capture = try d.decodeIfPresent(Capture.self, forKey: .capture) ?? Capture()
        image = try d.decodeIfPresent(Image.self, forKey: .image) ?? Image()
        ax = try d.decodeIfPresent(AX.self, forKey: .ax) ?? AX()
        input = try d.decodeIfPresent(Input.self, forKey: .input) ?? Input()
        gate = try d.decodeIfPresent(Gate.self, forKey: .gate) ?? Gate()
        redact = try d.decodeIfPresent(Redact.self, forKey: .redact) ?? Redact()
        transport = try d.decodeIfPresent(Transport.self, forKey: .transport) ?? Transport()
        prompt = try d.decodeIfPresent(Prompt.self, forKey: .prompt) ?? Prompt()
        loop = try d.decodeIfPresent(Loop.self, forKey: .loop) ?? Loop()
        log = try d.decodeIfPresent(Log.self, forKey: .log) ?? Log()
    }

    public static let defaultPath = "~/.gamma-skydive/config.json"

    public static func load(path: String? = nil) throws -> Config {
        let explicit = path != nil
        let p = (path ?? defaultPath).expandingTilde
        guard FileManager.default.fileExists(atPath: p) else {
            if explicit { throw ConfigError.unreadable(p) }
            return Config()
        }
        guard let data = FileManager.default.contents(atPath: p) else {
            throw ConfigError.unreadable(p)
        }
        return try decode(data)
    }

    public static func decode(_ data: Data) throws -> Config {
        guard let raw = try? JSONSerialization.jsonObject(with: data) else {
            throw ConfigError.invalidJSON("top level must be an object")
        }
        guard let object = raw as? [String: Any] else {
            throw ConfigError.invalidJSON("top level must be an object")
        }
        try validateUnknownKeys(object)
        do {
            let config = try JSONDecoder().decode(Config.self, from: data)
            try config.validate()
            return config
        } catch let e as ConfigError {
            throw e
        } catch {
            throw ConfigError.invalidJSON("\(error)")
        }
    }

    static let knownKeys: [String: Set<String>] = [
        "capture": ["max_fps", "change_threshold", "heartbeat_s", "ring_size", "max_edge", "settle_quiet_ms", "settle_max_ms"],
        "image": ["format", "quality"],
        "ax": ["max_elements", "max_nodes", "budget_ms", "include_offscreen", "no_controls_ttl_ms"],
        "input": ["mode", "ax_first", "ax_type_settle_ms", "click_hover_ms", "click_hold_ms"],
        "gate": ["stale_ms", "pointer_tolerance", "confirm", "max_clicks_per_sec"],
        "redact": ["apps"],
        "transport": ["endpoint", "base_url", "cloud", "connect_ms", "first_byte_ms", "timeout_ms", "retries"],
        "prompt": ["temperature", "top_p", "max_tokens", "max_elements", "history_limit", "verify_max_tokens", "coordinate_grid",
                   "coordinate_grid_interval", "thinking"],
        "loop": ["max_steps", "max_actions_per_step", "no_progress_limit", "verify_before_done",
                 "drift_compensation", "drift_compensation_max_px",
                 "coordinate_refinement", "coordinate_refinement_radius",
                 "frame_diff_observation"],
        "log": ["dir", "retain_days"],
    ]

    static func validateUnknownKeys(_ object: [String: Any]) throws {
        for (section, value) in object {
            guard let allowed = knownKeys[section] else { throw ConfigError.unknownKey(section) }
            guard let body = value as? [String: Any] else {
                throw ConfigError.invalidJSON("section \(section) must be an object")
            }
            for key in body.keys where !allowed.contains(key) {
                throw ConfigError.unknownKey("\(section).\(key)")
            }
            if section == "transport", let cloud = body["cloud"] {
                guard let cloudBody = cloud as? [String: Any] else {
                    throw ConfigError.invalidJSON("section transport.cloud must be an object")
                }
                for key in cloudBody.keys where !cloudKnownKeys.contains(key) {
                    throw ConfigError.unknownKey("transport.cloud.\(key)")
                }
            }
        }
    }

    static let cloudKnownKeys: Set<String> = ["base_url", "model"]

    public func validate() throws {
        guard (0.5...10).contains(capture.maxFPS) else { throw ConfigError.invalidValue("capture.max_fps") }
        guard (1...64).contains(capture.changeThreshold) else { throw ConfigError.invalidValue("capture.change_threshold") }
        guard capture.heartbeatS > 0 else { throw ConfigError.invalidValue("capture.heartbeat_s") }
        guard (4...512).contains(capture.ringSize) else { throw ConfigError.invalidValue("capture.ring_size") }
        guard (320...1600).contains(capture.maxEdge) else { throw ConfigError.invalidValue("capture.max_edge") }
        guard (50...5000).contains(capture.settleQuietMS) else { throw ConfigError.invalidValue("capture.settle_quiet_ms") }
        guard capture.settleMaxMS >= capture.settleQuietMS else { throw ConfigError.invalidValue("capture.settle_max_ms") }
        guard image.format == "jpeg" else { throw ConfigError.invalidValue("image.format") }
        guard (10...100).contains(image.quality) else { throw ConfigError.invalidValue("image.quality") }
        guard (1...200).contains(ax.maxElements) else { throw ConfigError.invalidValue("ax.max_elements") }
        guard (100...20000).contains(ax.maxNodes) else { throw ConfigError.invalidValue("ax.max_nodes") }
        guard (50...3000).contains(ax.budgetMS) else { throw ConfigError.invalidValue("ax.budget_ms") }
        guard (0...60000).contains(ax.noControlsTTLMS) else {
            throw ConfigError.invalidValue("ax.no_controls_ttl_ms")
        }
        guard ["dry_run", "drive"].contains(input.mode) else { throw ConfigError.invalidValue("input.mode") }
        guard (50...2000).contains(input.axTypeSettleMS) else { throw ConfigError.invalidValue("input.ax_type_settle_ms") }
        guard (0...1000).contains(input.clickHoverMS) else { throw ConfigError.invalidValue("input.click_hover_ms") }
        guard (0...1000).contains(input.clickHoldMS) else { throw ConfigError.invalidValue("input.click_hold_ms") }
        guard (100...10000).contains(gate.staleMS) else { throw ConfigError.invalidValue("gate.stale_ms") }
        guard ["sensitive", "standard", "assistive"].contains(gate.pointerTolerance) else {
            throw ConfigError.invalidValue("gate.pointer_tolerance")
        }
        guard (1...20).contains(gate.maxClicksPerSec) else { throw ConfigError.invalidValue("gate.max_clicks_per_sec") }
        guard (0...10).contains(transport.retries) else { throw ConfigError.invalidValue("transport.retries") }
        guard transport.connectMS > 0, transport.firstByteMS > 0, transport.timeoutMS > 0 else {
            throw ConfigError.invalidValue("transport timeouts")
        }
        guard (0...2).contains(prompt.temperature) else { throw ConfigError.invalidValue("prompt.temperature") }
        guard (0...1).contains(prompt.topP) else { throw ConfigError.invalidValue("prompt.top_p") }
        guard (1...8192).contains(prompt.maxTokens) else { throw ConfigError.invalidValue("prompt.max_tokens") }
        guard (1...120).contains(prompt.maxElements) else { throw ConfigError.invalidValue("prompt.max_elements") }
        guard (1...8).contains(prompt.historyLimit) else { throw ConfigError.invalidValue("prompt.history_limit") }
        guard (1...512).contains(prompt.verifyMaxTokens) else {
            throw ConfigError.invalidValue("prompt.verify_max_tokens")
        }
        guard (20...200).contains(prompt.coordinateGridInterval) else {
            throw ConfigError.invalidValue("prompt.coordinate_grid_interval")
        }
        guard (1...500).contains(loop.maxSteps) else { throw ConfigError.invalidValue("loop.max_steps") }
        guard (1...10).contains(loop.maxActionsPerStep) else { throw ConfigError.invalidValue("loop.max_actions_per_step") }
        guard (1...20).contains(loop.noProgressLimit) else { throw ConfigError.invalidValue("loop.no_progress_limit") }
        guard (0...1600).contains(loop.driftCompensationMaxPx) else {
            throw ConfigError.invalidValue("loop.drift_compensation_max_px")
        }
        guard (100...600).contains(loop.coordinateRefinementRadius) else {
            throw ConfigError.invalidValue("loop.coordinate_refinement_radius")
        }
        guard log.retainDays >= 0 else { throw ConfigError.invalidValue("log.retain_days") }
        guard URL(string: transport.baseURL) != nil else { throw ConfigError.invalidValue("transport.base_url") }
        guard ["local", "cloud"].contains(transport.endpoint) else {
            throw ConfigError.invalidValue("transport.endpoint")
        }
        guard Config.isHTTPURL(transport.cloud.baseURL) else {
            throw ConfigError.invalidValue("transport.cloud.base_url")
        }
        guard !transport.cloud.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ConfigError.invalidValue("transport.cloud.model")
        }
    }

    static func isHTTPURL(_ value: String) -> Bool {
        guard let url = URL(string: value),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return false }
        return true
    }

    public static let tokenEnv = "GAMMA_SKYDIVE_TOKEN"
    public static let cloudAPIKeyEnv = "GAMMA_SKYDIVE_CLOUD_API_KEY"

    public func resolveEndpoint(environment: [String: String] = ProcessInfo.processInfo.environment,
                                requireCloudAPIKey: Bool = true) throws -> ResolvedEndpoint
    {
        switch transport.endpoint {
        case "cloud":
            let rawKey = environment[Config.cloudAPIKeyEnv]?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if rawKey.isEmpty && requireCloudAPIKey {
                throw EndpointResolutionError.missingCloudAPIKey(Config.cloudAPIKeyEnv)
            }
            var base = transport.cloud.baseURL
            while base.hasSuffix("/") { base.removeLast() }
            return ResolvedEndpoint(kind: .cloud,
                                    baseURL: base,
                                    model: transport.cloud.model,
                                    token: rawKey.isEmpty ? nil : rawKey)
        default:
            let rawToken = environment[Config.tokenEnv] ?? ""
            return ResolvedEndpoint(kind: .local,
                                    baseURL: transport.baseURL,
                                    model: nil,
                                    token: rawToken.isEmpty ? nil : rawToken)
        }
    }
}

public enum EndpointResolutionError: Error, CustomStringConvertible, Equatable {
    case missingCloudAPIKey(String)
    case invalidBaseURL(String)

    public var description: String {
        switch self {
        case .missingCloudAPIKey(let key):
            return "missing environment variable \(key): required when transport.endpoint is cloud"
        case .invalidBaseURL(let value):
            return "invalid endpoint base url: \(value)"
        }
    }
}

public enum TransportEndpoint: String, Equatable, Sendable {
    case local
    case cloud
}

public struct ResolvedEndpoint: Equatable, Sendable {
    public let kind: TransportEndpoint
    public let baseURL: String
    public let model: String?
    public let token: String?

    public init(kind: TransportEndpoint, baseURL: String, model: String? = nil, token: String? = nil) {
        self.kind = kind
        self.baseURL = baseURL
        self.model = model
        self.token = token
    }

    public var isCloud: Bool { kind == .cloud }
    public var providesHealthProbes: Bool { kind == .local }

    public func chatCompletionsURL() throws -> URL {
        switch kind {
        case .local:
            guard let base = URL(string: baseURL),
                  let url = URL(string: "/v1/chat/completions", relativeTo: base)?.absoluteURL
            else {
                throw EndpointResolutionError.invalidBaseURL(baseURL + "/v1/chat/completions")
            }
            return url
        case .cloud:
            var base = baseURL
            while base.hasSuffix("/") { base.removeLast() }
            let full = base + "/chat/completions"
            guard let url = URL(string: full), let scheme = url.scheme?.lowercased(),
                  scheme == "http" || scheme == "https", let host = url.host, !host.isEmpty
            else {
                throw EndpointResolutionError.invalidBaseURL(full)
            }
            return url
        }
    }

    public func probeURL(path: String) throws -> URL {
        guard providesHealthProbes, let base = URL(string: baseURL),
              let url = URL(string: path, relativeTo: base)?.absoluteURL
        else {
            throw EndpointResolutionError.invalidBaseURL(baseURL + path)
        }
        return url
    }

    public func authorizationHeaderValue() -> String? {
        guard let token, !token.isEmpty else { return nil }
        return "Bearer \(token)"
    }

    public func prepare(_ request: ChatRequest) -> ChatRequest {
        var prepared = request
        prepared.model = isCloud ? model : nil
        return prepared
    }
}

public extension String {
    var expandingTilde: String {
        (self as NSString).expandingTildeInPath
    }
}
