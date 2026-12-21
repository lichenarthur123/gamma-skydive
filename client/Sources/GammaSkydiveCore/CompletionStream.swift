import Foundation

/// Splits streamed model text into complete action lines. A trailing line
/// without a newline is only delivered when the model stopped normally; a
/// `finish_reason=length` truncation drops it because it may be cut mid-line.
public struct CompletionLineBuffer: Sendable {
    private var buffer = ""

    public init() {}

    public mutating func feed(_ text: String) -> [String] {
        buffer += text
        var lines: [String] = []
        while let idx = buffer.unicodeScalars.firstIndex(of: "\n") {
            var line = String(buffer[buffer.startIndex..<idx])
            let next = buffer.unicodeScalars.index(after: idx)
            buffer = String(buffer[next...])
            if line.hasSuffix("\r") { line.removeLast() }
            line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty { lines.append(line) }
        }
        return lines
    }

    public mutating func finish(finishReason: String?) -> [String] {
        let rest = buffer
        buffer = ""
        guard finishReason == "stop" else { return [] }
        let line = rest.trimmingCharacters(in: .whitespacesAndNewlines)
        return line.isEmpty ? [] : [line]
    }
}
