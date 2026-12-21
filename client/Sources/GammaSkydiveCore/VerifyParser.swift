import Foundation

public enum VerifyVerdict: Equatable, Sendable {
    case ok(reason: String)
    case reject(reason: String)
    case unknown(reason: String)
}

/// Parses the verifier's single-line `ok "..."` / `reject "..."` / `unknown "..."`
/// response. Anything else is "no verdict" and treated as fail-open by the loop.
public enum VerifyParser {
    public static func parse(_ text: String?) -> VerifyVerdict? {
        guard let text else { return nil }
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })
        guard let line else { return nil }

        let word: String
        var rest = ""
        if let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) {
            word = String(line[..<space]).lowercased()
            rest = String(line[line.index(after: space)...]).trimmingCharacters(in: .whitespacesAndNewlines)
        } else {
            word = line.lowercased()
        }

        if rest.count >= 2, rest.hasPrefix("\""), rest.hasSuffix("\"") {
            rest = unescape(String(rest.dropFirst().dropLast()))
        }

        switch word {
        case "ok": return .ok(reason: rest)
        case "reject": return .reject(reason: rest)
        case "unknown": return .unknown(reason: rest)
        default: return nil
        }
    }

    private static func unescape(_ value: String) -> String {
        var out = ""
        var i = value.startIndex
        while i < value.endIndex {
            let c = value[i]
            if c == "\\", value.index(after: i) < value.endIndex {
                let next = value.index(after: i)
                switch value[next] {
                case "\"": out.append("\"")
                case "\\": out.append("\\")
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(value[next])
                }
                i = value.index(after: next)
            } else {
                out.append(c)
                i = value.index(after: i)
            }
        }
        return out
    }
}
