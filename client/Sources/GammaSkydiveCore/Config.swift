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
        public var baseURL: String = "http://10.10.10.1:8080"
        public var connectMS: Int = 2000
        public var firstByteMS: Int = 8000
        public var timeoutMS: Int = 30000
        public var retries: Int = 3

        public init() {}

        enum CodingKeys: String, CodingKey {
            case baseURL = "base_url"
            case connectMS = "connect_ms"
            case firstByteMS = "first_byte_ms"
            case timeoutMS = "timeout_ms"
            case retries
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Transport()
            baseURL = try d.decodeIfPresent(String.self, forKey: .baseURL) ?? def.baseURL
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

        public init() {}

        enum CodingKeys: String, CodingKey {
            case temperature
            case topP = "top_p"
            case maxTokens = "max_tokens"
            case maxElements = "max_elements"
            case historyLimit = "history_limit"
            case verifyMaxTokens = "verify_max_tokens"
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
        }
    }

    public struct Loop: Codable, Equatable, Sendable {
        public var maxSteps: Int = 40
        public var maxActionsPerStep: Int = 3
        public var noProgressLimit: Int = 3
        public var verifyBeforeDone: Bool = true

        public init() {}

        enum CodingKeys: String, CodingKey {
            case maxSteps = "max_steps"
            case maxActionsPerStep = "max_actions_per_step"
            case noProgressLimit = "no_progress_limit"
            case verifyBeforeDone = "verify_before_done"
        }

        public init(from decoder: Decoder) throws {
            let d = try decoder.container(keyedBy: CodingKeys.self)
            let def = Loop()
            maxSteps = try d.decodeIfPresent(Int.self, forKey: .maxSteps) ?? def.maxSteps
            maxActionsPerStep = try d.decodeIfPresent(Int.self, forKey: .maxActionsPerStep) ?? def.maxActionsPerStep
            noProgressLimit = try d.decodeIfPresent(Int.self, forKey: .noProgressLimit) ?? def.noProgressLimit
            verifyBeforeDone = try d.decodeIfPresent(Bool.self, forKey: .verifyBeforeDone) ?? def.verifyBeforeDone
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
        "transport": ["base_url", "connect_ms", "first_byte_ms", "timeout_ms", "retries"],
        "prompt": ["temperature", "top_p", "max_tokens", "max_elements", "history_limit", "verify_max_tokens"],
        "loop": ["max_steps", "max_actions_per_step", "no_progress_limit", "verify_before_done"],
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
        }
    }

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
        guard (1...512).contains(prompt.maxTokens) else { throw ConfigError.invalidValue("prompt.max_tokens") }
        guard (1...120).contains(prompt.maxElements) else { throw ConfigError.invalidValue("prompt.max_elements") }
        guard (1...8).contains(prompt.historyLimit) else { throw ConfigError.invalidValue("prompt.history_limit") }
        guard (1...512).contains(prompt.verifyMaxTokens) else {
            throw ConfigError.invalidValue("prompt.verify_max_tokens")
        }
        guard (1...500).contains(loop.maxSteps) else { throw ConfigError.invalidValue("loop.max_steps") }
        guard (1...10).contains(loop.maxActionsPerStep) else { throw ConfigError.invalidValue("loop.max_actions_per_step") }
        guard (1...20).contains(loop.noProgressLimit) else { throw ConfigError.invalidValue("loop.no_progress_limit") }
        guard log.retainDays >= 0 else { throw ConfigError.invalidValue("log.retain_days") }
        guard URL(string: transport.baseURL) != nil else { throw ConfigError.invalidValue("transport.base_url") }
    }
}

public extension String {
    var expandingTilde: String {
        (self as NSString).expandingTildeInPath
    }
}
