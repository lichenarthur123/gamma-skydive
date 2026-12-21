import Foundation

public struct SSEEvent: Equatable, Sendable {
    public var name: String
    public var data: String

    public init(name: String, data: String) {
        self.name = name
        self.data = data
    }
}

/// Incremental Server-Sent Events parser: feed bytes, get complete events.
public struct SSEParser: Sendable {
    private var buffer = ""
    private var name: String?
    private var dataLines: [String] = []

    public init() {}

    public mutating func feed(_ chunk: String) -> [SSEEvent] {
        buffer += chunk
        var events: [SSEEvent] = []
        // Scan scalar-wise: "\r\n" is a single Character, so a Character scan
        // never finds the line feed.
        while let idx = buffer.unicodeScalars.firstIndex(of: "\n") {
            var line = String(buffer[buffer.startIndex..<idx])
            let next = buffer.unicodeScalars.index(after: idx)
            buffer = String(buffer[next...])
            if line.hasSuffix("\r") { line.removeLast() }
            handle(line, into: &events)
        }
        return events
    }

    /// Drops a trailing event that was never closed by a blank line: the
    /// stream ended mid-event, so nothing of it is deliverable.
    public mutating func discard() {
        buffer = ""
        name = nil
        dataLines.removeAll()
    }

    private mutating func handle(_ line: String, into events: inout [SSEEvent]) {
        if line.isEmpty {
            dispatch(into: &events)
            return
        }
        if line.hasPrefix(":") { return }
        let field: String
        var value: String
        if let colon = line.firstIndex(of: ":") {
            field = String(line[..<colon])
            value = String(line[line.index(after: colon)...])
            if value.hasPrefix(" ") { value.removeFirst() }
        } else {
            field = line
            value = ""
        }
        switch field {
        case "event": name = value
        case "data": dataLines.append(value)
        default: break
        }
    }

    private mutating func dispatch(into events: inout [SSEEvent]) {
        defer {
            name = nil
            dataLines.removeAll()
        }
        guard !dataLines.isEmpty || name != nil else { return }
        events.append(SSEEvent(name: name ?? "message", data: dataLines.joined(separator: "\n")))
    }
}

/// Maps one SSE `data:` payload from `/v1/chat/completions` to typed events.
public enum StreamChunkMapper {
    public static func events(from data: String) -> [CompletionEvent] {
        let trimmed = data.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "[DONE]" { return [.done] }
        guard let raw = trimmed.data(using: .utf8),
              let chunk = try? JSONDecoder().decode(StreamChunk.self, from: raw)
        else {
            return [.error(InferenceErrorPayload(message: "malformed stream chunk",
                                                 type: "decode_error", code: "bad_chunk"))]
        }
        var events: [CompletionEvent] = []
        if let error = chunk.error {
            events.append(.error(error))
        }
        if let model = chunk.model, !model.isEmpty {
            events.append(.model(model))
        }
        if let usage = chunk.usage {
            events.append(.usage(usage))
        }
        for choice in chunk.choices ?? [] {
            if let content = choice.delta?.content, !content.isEmpty {
                events.append(.content(content))
            }
            if let finish = choice.finishReason, !finish.isEmpty {
                events.append(.finish(finish))
            }
        }
        return events
    }
}
