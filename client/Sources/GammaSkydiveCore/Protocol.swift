import Foundation

/// Wire models for `POST /v1/chat/completions`, per `CLIENT-HANDOFF.md` §3.

public struct HistoryItem: Codable, Equatable, Sendable {
    public var a: String
    public var r: String

    public init(a: String, r: String) {
        self.a = a
        self.r = r
    }
}

public struct ChatTemplateKwargs: Codable, Equatable, Sendable {
    public var enableThinking: Bool

    public init(enableThinking: Bool = false) {
        self.enableThinking = enableThinking
    }

    enum CodingKeys: String, CodingKey {
        case enableThinking = "enable_thinking"
    }
}

public struct StreamOptions: Codable, Equatable, Sendable {
    public var includeUsage: Bool

    public init(includeUsage: Bool = true) {
        self.includeUsage = includeUsage
    }

    enum CodingKeys: String, CodingKey {
        case includeUsage = "include_usage"
    }
}

public struct ContentPart: Codable, Equatable, Sendable {
    public struct ImageURL: Codable, Equatable, Sendable {
        public var url: String

        public init(url: String) { self.url = url }
    }

    public var type: String
    public var text: String?
    public var imageURL: ImageURL?

    public init(type: String, text: String? = nil, imageURL: ImageURL? = nil) {
        self.type = type
        self.text = text
        self.imageURL = imageURL
    }

    public static func text(_ value: String) -> ContentPart {
        ContentPart(type: "text", text: value)
    }

    public static func image(jpeg: Data) -> ContentPart {
        ContentPart(type: "image_url",
                    imageURL: ImageURL(url: "data:image/jpeg;base64,\(jpeg.base64EncodedString())"))
    }

    enum CodingKeys: String, CodingKey {
        case type, text
        case imageURL = "image_url"
    }
}

public enum ChatContent: Equatable, Sendable {
    case text(String)
    case parts([ContentPart])
}

extension ChatContent: Codable {
    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(String.self) {
            self = .text(value)
        } else {
            self = .parts(try container.decode([ContentPart].self))
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .text(let value): try container.encode(value)
        case .parts(let parts): try container.encode(parts)
        }
    }
}

public struct ChatMessage: Codable, Equatable, Sendable {
    public var role: String
    public var content: ChatContent

    public init(role: String, content: ChatContent) {
        self.role = role
        self.content = content
    }

    public static func system(_ text: String) -> ChatMessage {
        ChatMessage(role: "system", content: .text(text))
    }

    public static func user(text: String, images: [Data] = []) -> ChatMessage {
        if images.isEmpty {
            return ChatMessage(role: "user", content: .text(text))
        }
        var parts: [ContentPart] = [.text(text)]
        parts.append(contentsOf: images.map { .image(jpeg: $0) })
        return ChatMessage(role: "user", content: .parts(parts))
    }
}

public struct ChatRequest: Codable, Equatable, Sendable {
    public var model: String?
    public var messages: [ChatMessage]
    public var temperature: Double?
    public var topP: Double?
    public var maxTokens: Int?
    public var stream: Bool?
    public var chatTemplateKwargs: ChatTemplateKwargs?
    public var guidedGrammar: String?
    public var streamOptions: StreamOptions?

    public init(messages: [ChatMessage], temperature: Double? = nil, topP: Double? = nil,
                maxTokens: Int? = nil, stream: Bool? = nil,
                chatTemplateKwargs: ChatTemplateKwargs? = nil,
                guidedGrammar: String? = nil, streamOptions: StreamOptions? = nil,
                model: String? = nil)
    {
        self.model = model
        self.messages = messages
        self.temperature = temperature
        self.topP = topP
        self.maxTokens = maxTokens
        self.stream = stream
        self.chatTemplateKwargs = chatTemplateKwargs
        self.guidedGrammar = guidedGrammar
        self.streamOptions = streamOptions
    }

    enum CodingKeys: String, CodingKey {
        case model, messages, temperature, stream
        case topP = "top_p"
        case maxTokens = "max_tokens"
        case chatTemplateKwargs = "chat_template_kwargs"
        case guidedGrammar = "guided_grammar"
        case streamOptions = "stream_options"
    }
}

public struct ChatUsage: Codable, Equatable, Sendable {
    public var promptTokens: Int?
    public var completionTokens: Int?
    public var totalTokens: Int?

    public init(promptTokens: Int? = nil, completionTokens: Int? = nil, totalTokens: Int? = nil) {
        self.promptTokens = promptTokens
        self.completionTokens = completionTokens
        self.totalTokens = totalTokens
    }

    enum CodingKeys: String, CodingKey {
        case promptTokens = "prompt_tokens"
        case completionTokens = "completion_tokens"
        case totalTokens = "total_tokens"
    }
}

public struct InferenceErrorPayload: Codable, Equatable, Sendable {
    public var message: String?
    public var type: String?
    public var code: String?

    public init(message: String? = nil, type: String? = nil, code: String? = nil) {
        self.message = message
        self.type = type
        self.code = code
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        if let value = try? container.decode(String.self, forKey: .code) {
            code = value
        } else if let value = try? container.decode(Int.self, forKey: .code) {
            code = String(value)
        } else {
            code = nil
        }
    }

    enum CodingKeys: String, CodingKey { case message, type, code }
}

public struct InferenceError: Error, Equatable, Sendable, CustomStringConvertible {
    public var status: Int?
    public var code: String
    public var message: String
    public var retryable: Bool

    public init(status: Int? = nil, code: String, message: String, retryable: Bool = false) {
        self.status = status
        self.code = code
        self.message = message
        self.retryable = retryable
    }

    public var description: String {
        if let status {
            return "HTTP \(status) \(code): \(message)"
        }
        return "\(code): \(message)"
    }

    public static func http(status: Int, body: String) -> InferenceError {
        let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: Data(body.utf8))
        let payload = envelope?.error
        let retryable = [429, 503, 504].contains(status)
        let fallbackCode: String
        switch status {
        case 400: fallbackCode = "invalid_request"
        case 401: fallbackCode = "unauthorized"
        case 413: fallbackCode = "payload_too_large"
        case 429: fallbackCode = "rate_limited"
        case 503: fallbackCode = "model_not_ready"
        case 504: fallbackCode = "upstream_timeout"
        default: fallbackCode = "http_error"
        }
        let message = payload?.message ?? (body.isEmpty ? "server returned HTTP \(status)" : String(body.prefix(300)))
        return InferenceError(status: status, code: payload?.code ?? fallbackCode,
                              message: message, retryable: retryable)
    }

    public static func stream(_ payload: InferenceErrorPayload) -> InferenceError {
        InferenceError(status: nil, code: payload.code ?? "stream_error",
                       message: payload.message ?? "upstream stream error", retryable: false)
    }

    private struct ErrorEnvelope: Decodable {
        var error: InferenceErrorPayload?
    }
}

public struct StreamChunk: Decodable, Equatable, Sendable {
    public struct Delta: Decodable, Equatable, Sendable {
        public var role: String?
        public var content: String?
    }

    public struct Choice: Decodable, Equatable, Sendable {
        public var index: Int?
        public var delta: Delta?
        public var finishReason: String?

        enum CodingKeys: String, CodingKey {
            case index, delta
            case finishReason = "finish_reason"
        }
    }

    public var model: String?
    public var choices: [Choice]?
    public var usage: ChatUsage?
    public var error: InferenceErrorPayload?
}

public struct CompletionResponse: Decodable, Equatable, Sendable {
    public struct Message: Decodable, Equatable, Sendable {
        public var role: String?
        public var content: String?
    }

    public struct Choice: Decodable, Equatable, Sendable {
        public var index: Int?
        public var message: Message?
        public var finishReason: String?

        enum CodingKeys: String, CodingKey {
            case index, message
            case finishReason = "finish_reason"
        }
    }

    public var model: String?
    public var choices: [Choice]?
    public var usage: ChatUsage?
    public var error: InferenceErrorPayload?
}

public enum CompletionEvent: Equatable, Sendable {
    case model(String)
    case content(String)
    case finish(String)
    case usage(ChatUsage)
    case error(InferenceErrorPayload)
    case done
}

public struct CompletionResult: Equatable, Sendable {
    public var text: String
    public var finishReason: String?
    public var usage: ChatUsage?
    public var model: String

    public init(text: String, finishReason: String? = nil, usage: ChatUsage? = nil, model: String = "") {
        self.text = text
        self.finishReason = finishReason
        self.usage = usage
        self.model = model
    }
}

public struct ActionResult: Codable, Equatable, Sendable {
    public var actionID: String
    public var status: String
    public var error: String?
    public var via: String
    public var ms: Int
    public var settled: Bool

    public init(actionID: String, status: String, error: String? = nil, via: String, ms: Int, settled: Bool = false) {
        self.actionID = actionID
        self.status = status
        self.error = error
        self.via = via
        self.ms = ms
        self.settled = settled
    }

    public static func ok(_ via: String, ms: Int) -> ActionResult {
        ActionResult(actionID: "", status: "ok", via: via, ms: ms)
    }

    public static func failed(_ error: String, via: String = "none", ms: Int = 0) -> ActionResult {
        ActionResult(actionID: "", status: "error", error: error, via: via, ms: ms)
    }

    enum CodingKeys: String, CodingKey {
        case actionID = "action_id"
        case status, error, via, ms, settled
    }
}

public struct StepRecord: Codable, Equatable, Sendable {
    public struct FrameRef: Codable, Equatable, Sendable {
        public var id: String
        public var seq: UInt32
        public var ts: Int
        public var hash: String
    }

    public struct TableRef: Codable, Equatable, Sendable {
        public var id: String
        public var n: Int
    }

    public struct Timing: Codable, Equatable, Sendable {
        public var captureMS: Int
        public var uploadMS: Int
        public var ttftMS: Int
        public var decodeMS: Int
        public var settleMS: Int

        public init(captureMS: Int = 0, uploadMS: Int = 0, ttftMS: Int = 0, decodeMS: Int = 0, settleMS: Int = 0) {
            self.captureMS = captureMS
            self.uploadMS = uploadMS
            self.ttftMS = ttftMS
            self.decodeMS = decodeMS
            self.settleMS = settleMS
        }

        enum CodingKeys: String, CodingKey {
            case captureMS = "capture_ms"
            case uploadMS = "upload_ms"
            case ttftMS = "ttft_ms"
            case decodeMS = "decode_ms"
            case settleMS = "settle_ms"
        }
    }

    public var ts: Int
    public var session: String
    public var step: Int
    public var task: String
    public var frame: FrameRef
    public var table: TableRef
    public var promptDigest: String
    public var model: String
    public var raw: String
    public var actions: [String]
    public var results: [ActionResult]
    public var timing: Timing
    public var usage: ChatUsage?

    public init(ts: Int, session: String, step: Int, task: String, frame: FrameRef, table: TableRef,
                promptDigest: String, model: String, raw: String, actions: [String],
                results: [ActionResult], timing: Timing, usage: ChatUsage? = nil)
    {
        self.ts = ts
        self.session = session
        self.step = step
        self.task = task
        self.frame = frame
        self.table = table
        self.promptDigest = promptDigest
        self.model = model
        self.raw = raw
        self.actions = actions
        self.results = results
        self.timing = timing
        self.usage = usage
    }

    enum CodingKeys: String, CodingKey {
        case ts, session, step, task, frame, table, model, raw, actions, results, timing, usage
        case promptDigest = "prompt_digest"
    }
}
