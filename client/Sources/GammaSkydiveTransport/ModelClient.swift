import Foundation
import GammaSkydiveCore

public enum TransportError: Error, CustomStringConvertible {
    case invalidBaseURL(String)
    case http(Int)
    case httpDetail(Int, String)
    case notReady(String)

    public var description: String {
        switch self {
        case .invalidBaseURL(let s): return "invalid base url: \(s)"
        case .http(let code): return "server returned HTTP \(code)"
        case .httpDetail(let code, let body): return "server returned HTTP \(code): \(body)"
        case .notReady(let body): return "server not ready: \(body)"
        }
    }
}

/// HTTP + SSE client for the raw model gateway `POST /v1/chat/completions`.
public final class ModelClient: ModelTransport {
    private let baseURL: URL
    private let token: String?
    private let config: Config.Transport
    private let session: URLSession
    private let lock = NSLock()
    private var current: Task<Void, Never>?

    public init(baseURL: String, token: String?, config: Config.Transport) throws {
        guard let url = URL(string: baseURL) else { throw TransportError.invalidBaseURL(baseURL) }
        self.baseURL = url
        self.token = token
        self.config = config

        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = Double(min(config.firstByteMS, config.timeoutMS)) / 1000
        cfg.timeoutIntervalForResource = Double(config.timeoutMS) / 1000
        cfg.waitsForConnectivity = false
        cfg.httpShouldUsePipelining = true
        session = URLSession(configuration: cfg)
    }

    public func stream(_ request: ChatRequest) -> AsyncThrowingStream<CompletionEvent, Error> {
        AsyncThrowingStream { continuation in
            let task = Task { [weak self] in
                guard let self else {
                    continuation.finish()
                    return
                }
                do {
                    try await self.runStream(request, continuation: continuation)
                    continuation.finish()
                } catch is CancellationError {
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            setCurrent(task)
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    public func cancel() {
        lock.lock()
        let task = current
        current = nil
        lock.unlock()
        task?.cancel()
    }

    public func complete(_ request: ChatRequest) async throws -> CompletionResult {
        var attempt = 0
        var payload = request
        var timeoutRetried = false

        while true {
            if Task.isCancelled { throw CancellationError() }
            do {
                let body = try JSONEncoder().encode(payload)
                let urlRequest = try makeRequest(path: "/v1/chat/completions", body: body,
                                                 accept: "application/json")
                let (data, response) = try await session.data(for: urlRequest)
                guard let http = response as? HTTPURLResponse else {
                    throw InferenceError(status: nil, code: "bad_response",
                                         message: "non-HTTP response", retryable: false)
                }
                guard (200..<300).contains(http.statusCode) else {
                    throw InferenceError.http(status: http.statusCode,
                                              body: String(decoding: data, as: UTF8.self))
                }
                guard let decoded = try? JSONDecoder().decode(CompletionResponse.self, from: data) else {
                    throw InferenceError(status: http.statusCode, code: "bad_response",
                                         message: "response is not valid chat completion JSON",
                                         retryable: false)
                }
                if let error = decoded.error { throw InferenceError.stream(error) }
                let choice = decoded.choices?.first
                let header = http.value(forHTTPHeaderField: "X-Model-Version")
                let model = (header?.isEmpty == false ? header : nil) ?? decoded.model ?? ""
                return CompletionResult(text: choice?.message?.content ?? "",
                                        finishReason: choice?.finishReason,
                                        usage: decoded.usage,
                                        model: model)
            } catch let error as InferenceError {
                if Task.isCancelled { throw CancellationError() }
                if try await shouldRetry(error, attempt: &attempt, timeoutRetried: &timeoutRetried,
                                         payload: &payload) { continue }
                throw error
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as URLError {
                if Task.isCancelled || error.code == .cancelled { throw CancellationError() }
                let wrapped = InferenceError(status: nil, code: "network_error",
                                             message: error.localizedDescription, retryable: true)
                if try await shouldRetry(wrapped, attempt: &attempt, timeoutRetried: &timeoutRetried,
                                         payload: &payload) { continue }
                throw wrapped
            }
        }
    }

    public func health() async -> (status: Int, body: String) {
        await get(path: "/healthz")
    }

    public func ready() async -> (status: Int, body: String) {
        await get(path: "/readyz")
    }

    private func runStream(_ request: ChatRequest,
                           continuation: AsyncThrowingStream<CompletionEvent, Error>.Continuation) async throws
    {
        var attempt = 0
        var payload = request
        var timeoutRetried = false
        var emittedContent = false

        while true {
            if Task.isCancelled { return }
            do {
                let body = try JSONEncoder().encode(payload)
                let urlRequest = try makeRequest(path: "/v1/chat/completions", body: body,
                                                 accept: "text/event-stream")
                let (bytes, response) = try await session.bytes(for: urlRequest)
                guard let http = response as? HTTPURLResponse else {
                    throw InferenceError(status: nil, code: "bad_response",
                                         message: "non-HTTP response", retryable: false)
                }
                guard (200..<300).contains(http.statusCode) else {
                    var data = Data()
                    for try await byte in bytes {
                        data.append(byte)
                        if data.count >= 8192 { break }
                    }
                    throw InferenceError.http(status: http.statusCode,
                                              body: String(decoding: data, as: UTF8.self))
                }
                if let version = http.value(forHTTPHeaderField: "X-Model-Version"), !version.isEmpty {
                    continuation.yield(.model(version))
                }
                var parser = SSEParser()
                var lineBytes: [UInt8] = []
                byteLoop: for try await byte in bytes {
                    if Task.isCancelled { return }
                    if byte == 0x0A {
                        let line = String(decoding: lineBytes, as: UTF8.self)
                        lineBytes.removeAll(keepingCapacity: true)
                        for sse in parser.feed(line + "\n") {
                            for event in StreamChunkMapper.events(from: sse.data) {
                                switch event {
                                case .error(let payload):
                                    throw InferenceError.stream(payload)
                                case .content:
                                    emittedContent = true
                                    continuation.yield(event)
                                case .done:
                                    continuation.yield(.done)
                                    break byteLoop
                                default:
                                    continuation.yield(event)
                                }
                            }
                        }
                    } else {
                        lineBytes.append(byte)
                    }
                }
                return
            } catch let error as InferenceError {
                if Task.isCancelled { return }
                guard !emittedContent else { throw error }
                if try await shouldRetry(error, attempt: &attempt, timeoutRetried: &timeoutRetried,
                                         payload: &payload) { continue }
                throw error
            } catch is CancellationError {
                return
            } catch let error as URLError {
                if Task.isCancelled || error.code == .cancelled { return }
                guard !emittedContent else { throw error }
                let wrapped = InferenceError(status: nil, code: "network_error",
                                             message: error.localizedDescription, retryable: true)
                if try await shouldRetry(wrapped, attempt: &attempt, timeoutRetried: &timeoutRetried,
                                         payload: &payload) { continue }
                throw wrapped
            }
        }
    }

    private func shouldRetry(_ error: InferenceError, attempt: inout Int, timeoutRetried: inout Bool,
                             payload: inout ChatRequest) async throws -> Bool
    {
        if Task.isCancelled { throw CancellationError() }
        guard error.retryable else { return false }
        if error.status == 504 {
            guard !timeoutRetried, attempt < config.retries else { return false }
            timeoutRetried = true
            let current = payload.maxTokens ?? 128
            payload.maxTokens = max(1, current / 2)
        } else {
            guard attempt < config.retries else { return false }
        }
        attempt += 1
        let delay = 0.5 * pow(2.0, Double(attempt - 1))
        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        if Task.isCancelled { throw CancellationError() }
        return true
    }

    private func get(path: String) async -> (Int, String) {
        do {
            var request = try makeRequest(path: path, body: nil, accept: "application/json")
            request.httpMethod = "GET"
            let (data, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (status, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (0, "\(error)")
        }
    }

    private func makeRequest(path: String, body: Data?, accept: String) throws -> URLRequest {
        guard let url = URL(string: path, relativeTo: baseURL) else {
            throw TransportError.invalidBaseURL(baseURL.absoluteString + path)
        }
        var request = URLRequest(url: url)
        request.httpMethod = body == nil ? "GET" : "POST"
        request.timeoutInterval = Double(config.timeoutMS) / 1000
        if let token, !token.isEmpty {
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        }
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(accept, forHTTPHeaderField: "Accept")
        request.httpBody = body
        return request
    }

    private func setCurrent(_ task: Task<Void, Never>) {
        lock.lock()
        current = task
        lock.unlock()
    }
}
