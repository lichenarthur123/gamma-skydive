import Foundation

public enum MouseButton: String, Codable, Equatable, Sendable {
    case left, right, middle
}

public enum Verb: String, Codable, CaseIterable, Sendable {
    case click, double, right, move, drag, scroll, type, select, append, focus, press, open, wait, point, say, done, fail
}

public struct Point: Equatable, Sendable {
    public var x: Int
    public var y: Int
    public init(_ x: Int, _ y: Int) {
        self.x = x
        self.y = y
    }
}

public enum Target: Equatable, Sendable {
    case element(Int)
    case point(Point)
}

/// One parsed action line.
public struct Action: Equatable, Sendable {
    public var verb: Verb
    public var target: Target?
    public var button: MouseButton?
    public var count: Int?
    public var text: String?
    public var keys: [String]?
    public var dy: Int?
    public var to: Point?
    /// Intermediate waypoints visited between `target` and `to` (drag only).
    public var via: [Point]
    public var ms: Int?
    public var label: String?

    public init(verb: Verb, target: Target? = nil, button: MouseButton? = nil, count: Int? = nil,
                text: String? = nil, keys: [String]? = nil, dy: Int? = nil, to: Point? = nil,
                via: [Point] = [], ms: Int? = nil, label: String? = nil)
    {
        self.verb = verb
        self.target = target
        self.button = button
        self.count = count
        self.text = text
        self.keys = keys
        self.dy = dy
        self.to = to
        self.via = via
        self.ms = ms
        self.label = label
    }

    public var elementNumber: Int? {
        if case .element(let n) = target { return n }
        return nil
    }

    /// Verbs whose execution can change the screen; used by the no-effect check.
    public var changesScreen: Bool {
        switch verb {
        case .click, .double, .right, .drag, .scroll, .type, .select, .append, .press, .open:
            return true
        case .move, .focus, .wait, .point, .say, .done, .fail:
            return false
        }
    }

    /// Verbs after which the rest of the step is abandoned: the model must see
    /// the result of opening something, waiting, or committing a key.
    public var endsStep: Bool {
        switch verb {
        case .open, .wait, .done, .fail:
            return true
        case .press:
            let keys = keys ?? []
            return keys.count == 1 && ["return", "escape"].contains(keys[0].lowercased())
        default:
            return false
        }
    }

    /// Canonical line, used in logs and history.
    public var line: String {
        var parts: [String] = [verb.rawValue]
        switch target {
        case .element(let n): parts.append("#\(n)")
        case .point(let p): parts.append("\(p.x) \(p.y)")
        case nil: break
        }
        if verb == .drag {
            for p in via { parts.append("\(p.x) \(p.y)") }
        }
        if let to { parts.append("\(to.x) \(to.y)") }
        if let button, verb == .click { parts.append(button.rawValue) }
        if let count, verb == .click { parts.append("\(count)") }
        if let dy { parts.append("\(dy)") }
        if let ms { parts.append("\(ms)") }
        if let keys { parts.append(keys.joined(separator: "+")) }
        if let text { parts.append("\"\(text.replacingOccurrences(of: "\"", with: "\\\""))\"") }
        if let label { parts.append("\"\(label)\"") }
        return parts.joined(separator: " ")
    }
}

public enum ParseError: Error, Equatable, CustomStringConvertible {
    case empty
    case unknownVerb(String)
    case badArguments(String)
    case unterminatedString

    public var description: String {
        switch self {
        case .empty: return "empty line"
        case .unknownVerb(let v): return "unknown verb: \(v)"
        case .badArguments(let m): return "bad arguments: \(m)"
        case .unterminatedString: return "unterminated string"
        }
    }
}

public enum ValidationError: Error, Equatable, CustomStringConvertible {
    case verbNotInCaps(String)
    case elementOutOfRange
    case pointOutOfBounds
    case badCount
    case textTooLong
    case unknownKey(String)
    case badOpenTarget
    case badArguments(String)

    public var description: String {
        switch self {
        case .verbNotInCaps(let v): return "verb not in caps: \(v)"
        case .elementOutOfRange: return "element number out of range"
        case .pointOutOfBounds: return "point out of bounds"
        case .badCount: return "click count must be 1...3"
        case .textTooLong: return "text longer than 2000 characters"
        case .unknownKey(let k): return "unknown key: \(k)"
        case .badOpenTarget: return "open target must be an app name or a known folder"
        case .badArguments(let m): return "bad arguments: \(m)"
        }
    }
}

public enum LineParser {
    enum Token: Equatable {
        case word(String)
        case string(String)
    }

    static func normalizedLine(_ raw: String) -> String {
        var line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if line.count >= 2, line.hasPrefix("`"), line.hasSuffix("`") {
            line = String(line.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        if line.lowercased().hasPrefix("act ") {
            line = String(line.dropFirst(4)).trimmingCharacters(in: .whitespaces)
        }
        return line
    }

    /// Splits a synthesized line such as `type "hello" and press enter` into
    /// standalone action clauses at `and` / `then` connectors outside quoted
    /// strings. Returns nil unless the line yields at least two clauses and
    /// every clause parses, so `parse` keeps rejecting the raw compound line.
    public static func splitCompound(_ raw: String) -> [String]? {
        let line = normalizedLine(raw)
        guard !line.isEmpty else { return nil }
        let chars = Array(line)
        var parts: [String] = []
        var current = ""
        var inQuote = false
        var escaped = false
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuote {
                current.append(c)
                if escaped {
                    escaped = false
                } else if c == "\\" {
                    escaped = true
                } else if c == "\"" {
                    inQuote = false
                }
                i += 1
                continue
            }
            if c == "\"" {
                inQuote = true
                current.append(c)
                i += 1
                continue
            }
            if c == " " || c == "\t" {
                var j = i
                while j < chars.count, chars[j] == " " || chars[j] == "\t" { j += 1 }
                var k = j
                while k < chars.count, chars[k].isLetter { k += 1 }
                let word = String(chars[j..<k]).lowercased()
                let boundary = k == chars.count || chars[k] == " " || chars[k] == "\t"
                let clause = current.trimmingCharacters(in: .whitespaces)
                if (word == "and" || word == "then"), boundary, !clause.isEmpty {
                    parts.append(clause)
                    current = ""
                    i = k
                    continue
                }
                current.append(contentsOf: chars[i..<j])
                i = j
                continue
            }
            current.append(c)
            i += 1
        }
        let tail = current.trimmingCharacters(in: .whitespaces)
        if !tail.isEmpty { parts.append(tail) }
        guard parts.count >= 2 else { return nil }
        for part in parts {
            guard case .success = parse(part) else { return nil }
        }
        return parts
    }

    public static func parse(_ raw: String) -> Result<Action, ParseError> {
        let line = normalizedLine(raw)
        guard !line.isEmpty else { return .failure(.empty) }
        guard let space = line.firstIndex(where: { $0 == " " || $0 == "\t" }) else {
            return parseVerbOnly(String(line))
        }
        let verbWord = String(line[..<space]).lowercased()
        guard let verb = Verb(rawValue: verbWord) else { return .failure(.unknownVerb(verbWord)) }
        let rest = String(line[line.index(after: space)...]).trimmingCharacters(in: .whitespaces)
        do {
            return .success(try build(verb, tokenize(rest)))
        } catch let e as ParseError {
            return .failure(e)
        } catch {
            return .failure(.badArguments("\(error)"))
        }
    }

    static func parseVerbOnly(_ word: String) -> Result<Action, ParseError> {
        let v = word.lowercased()
        guard let verb = Verb(rawValue: v) else { return .failure(.unknownVerb(word)) }
        return .failure(.badArguments("\(verb.rawValue) needs arguments"))
    }

    static func tokenize(_ s: String) throws -> [Token] {
        var tokens: [Token] = []
        var i = s.startIndex
        while i < s.endIndex {
            let c = s[i]
            if c == " " || c == "\t" {
                i = s.index(after: i)
                continue
            }
            if c == "\"" {
                var out = ""
                var j = s.index(after: i)
                var closed = false
                while j < s.endIndex {
                    let ch = s[j]
                    if ch == "\\" {
                        let next = s.index(after: j)
                        guard next < s.endIndex else { throw ParseError.unterminatedString }
                        switch s[next] {
                        case "\"": out.append("\"")
                        case "\\": out.append("\\")
                        case "n": out.append("\n")
                        case "t": out.append("\t")
                        default: out.append(s[next])
                        }
                        j = s.index(after: next)
                        continue
                    }
                    if ch == "\"" {
                        closed = true
                        j = s.index(after: j)
                        break
                    }
                    out.append(ch)
                    j = s.index(after: j)
                }
                guard closed else { throw ParseError.unterminatedString }
                tokens.append(.string(out))
                i = j
                continue
            }
            var out = ""
            var j = i
            while j < s.endIndex, s[j] != " ", s[j] != "\t" {
                out.append(s[j])
                j = s.index(after: j)
            }
            tokens.append(.word(out))
            i = j
        }
        return tokens
    }

    static func int(_ t: Token?) throws -> Int {
        guard case .word(let w)? = t, let v = Int(w) else {
            throw ParseError.badArguments("expected a number")
        }
        return v
    }

    static func word(_ t: Token?) throws -> String {
        switch t {
        case .word(let w)?: return w
        case .string(let s)?: return s
        default: throw ParseError.badArguments("expected a word")
        }
    }

    /// Parses `#N` or two integers. Returns the target and the remaining tokens.
    static func target(_ tokens: [Token]) throws -> (Target, ArraySlice<Token>) {
        guard let first = tokens.first else { throw ParseError.badArguments("expected a target") }
        if case .word(let w) = first, w.hasPrefix("#") {
            guard let n = Int(w.dropFirst()) else { throw ParseError.badArguments("bad element number") }
            return (.element(n), tokens.dropFirst())
        }
        guard tokens.count >= 2 else { throw ParseError.badArguments("expected x y") }
        let x = try int(tokens[0])
        let y = try int(tokens[1])
        return (.point(Point(x, y)), tokens.dropFirst(2))
    }

    static func build(_ verb: Verb, _ tokens: [Token]) throws -> Action {
        switch verb {
        case .click:
            let (t, rest) = try target(tokens)
            var action = Action(verb: .click, target: t, button: .left, count: 1)
            var tail = rest
            if let first = tail.first, case .word(let w) = first,
               let b = MouseButton(rawValue: w.lowercased())
            {
                action.button = b
                tail = tail.dropFirst()
            }
            if let first = tail.first {
                action.count = try int(first)
                tail = tail.dropFirst()
            }
            guard tail.isEmpty else { throw ParseError.badArguments("trailing tokens") }
            return action
        case .double, .right:
            let (t, rest) = try target(tokens)
            guard rest.isEmpty else { throw ParseError.badArguments("trailing tokens") }
            return Action(verb: verb, target: t, button: verb == .right ? .right : .left, count: verb == .double ? 2 : 1)
        case .move:
            let (t, rest) = try target(tokens)
            guard rest.isEmpty else { throw ParseError.badArguments("trailing tokens") }
            return Action(verb: .move, target: t)
        case .drag:
            guard tokens.count >= 4, tokens.count % 2 == 0 else {
                throw ParseError.badArguments("drag needs x1 y1 x2 y2 [x3 y3 ...]")
            }
            var points: [Point] = []
            for i in stride(from: 0, to: tokens.count, by: 2) {
                points.append(Point(try int(tokens[i]), try int(tokens[i + 1])))
            }
            guard points.count <= maxDragPoints else {
                throw ParseError.badArguments("drag supports at most \(maxDragPoints) points")
            }
            return Action(verb: .drag, target: .point(points[0]), to: points.last,
                          via: Array(points.dropFirst().dropLast()))
        case .scroll:
            let (t, rest) = try target(tokens)
            var tail = rest
            if let first = tail.first, case .word("dy") = first { tail = tail.dropFirst() }
            guard tail.count == 1 else { throw ParseError.badArguments("scroll needs dy") }
            return Action(verb: .scroll, target: t, dy: try int(tail.first))
        case .type:
            if tokens.count == 1, case .string(let s) = tokens[0] {
                return Action(verb: .type, text: s)
            }
            if tokens.count == 2, case .string(let s) = tokens[1] {
                let (t, _) = try target(Array(tokens.prefix(1)))
                if case .element = t { return Action(verb: .type, target: t, text: s) }
            }
            throw ParseError.badArguments("type needs \"text\" or #N \"text\"")
        case .select:
            guard tokens.count == 2, case .string(let s) = tokens[1] else {
                throw ParseError.badArguments("select needs #N \"option\"")
            }
            let (t, _) = try target(Array(tokens.prefix(1)))
            guard case .element = t else { throw ParseError.badArguments("select needs #N") }
            return Action(verb: .select, target: t, text: s)
        case .append:
            if tokens.count == 1, case .string(let s) = tokens[0] {
                return Action(verb: .append, text: s)
            }
            if tokens.count == 2, case .string(let s) = tokens[1] {
                let (t, _) = try target(Array(tokens.prefix(1)))
                if case .element = t { return Action(verb: .append, target: t, text: s) }
            }
            throw ParseError.badArguments("append needs \"text\" or #N \"text\"")
        case .focus:
            let (t, rest) = try target(tokens)
            guard case .element = t else { throw ParseError.badArguments("focus needs #N") }
            guard rest.isEmpty else { throw ParseError.badArguments("trailing tokens") }
            return Action(verb: .focus, target: t)
        case .press:
            guard tokens.count == 1 else { throw ParseError.badArguments("press needs one chord") }
            let chord = try word(tokens[0])
            let keys = chord.split(separator: "+").map(String.init)
            guard !keys.isEmpty else { throw ParseError.badArguments("empty chord") }
            return Action(verb: .press, keys: keys)
        case .open:
            let name: String
            if tokens.count == 1, case .string(let s) = tokens[0] {
                name = s
            } else {
                var parts: [String] = []
                for t in tokens {
                    if case .word(let w) = t { parts.append(w) }
                    else if case .string(let s) = t { parts.append(s) }
                }
                name = parts.joined(separator: " ")
            }
            guard !name.isEmpty else { throw ParseError.badArguments("open needs a name") }
            return Action(verb: .open, text: name)
        case .wait:
            guard tokens.count == 1 else { throw ParseError.badArguments("wait needs ms") }
            return Action(verb: .wait, ms: try int(tokens.first))
        case .point:
            let (t, rest) = try target(tokens)
            var action = Action(verb: .point, target: t)
            if let first = rest.first {
                if case .string(let s) = first { action.label = s }
                else { throw ParseError.badArguments("point label must be quoted") }
            }
            return action
        case .say, .done, .fail:
            if tokens.count == 1, case .string(let s) = tokens[0] {
                return Action(verb: verb, text: s)
            }
            var parts: [String] = []
            for t in tokens {
                if case .word(let w) = t { parts.append(w) }
                else if case .string(let s) = t { parts.append(s) }
            }
            let text = parts.joined(separator: " ")
            guard !text.isEmpty else { throw ParseError.badArguments("\(verb.rawValue) needs text") }
            return Action(verb: verb, text: text)
        }
    }

    public static let maxDragPoints = 32

    public static let knownKeys: Set<String> = {
        var keys: Set<String> = ["return", "enter", "tab", "escape", "esc", "space", "delete", "backspace",
                                 "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
                                 "cmd", "command", "ctrl", "control", "alt", "option", "shift"]
        for c in "abcdefghijklmnopqrstuvwxyz" { keys.insert(String(c)) }
        for d in 0...9 { keys.insert(String(d)) }
        for f in 1...12 { keys.insert("f\(f)") }
        keys.formUnion(["-", "=", "[", "]", ";", "'", ",", ".", "/", "\\", "`"])
        return keys
    }()

    public static func validate(_ action: Action, caps: Set<Verb>, imageWidth: Int, imageHeight: Int) -> Result<Void, ValidationError> {
        guard caps.contains(action.verb) else { return .failure(.verbNotInCaps(action.verb.rawValue)) }
        func check(_ p: Point) -> Bool {
            p.x >= 0 && p.y >= 0 && p.x < imageWidth && p.y < imageHeight
        }
        switch action.target {
        case .element(let n):
            guard n >= 1 else { return .failure(.elementOutOfRange) }
        case .point(let p):
            guard check(p) else { return .failure(.pointOutOfBounds) }
        case nil:
            break
        }
        if let to = action.to, !check(to) { return .failure(.pointOutOfBounds) }
        for p in action.via where !check(p) { return .failure(.pointOutOfBounds) }
        if let count = action.count, !(1...3).contains(count) { return .failure(.badCount) }
        if let text = action.text, text.count > 2000 { return .failure(.textTooLong) }
        if action.verb == .select {
            guard action.elementNumber != nil else { return .failure(.badArguments("select needs #N")) }
            guard let option = action.text, !option.isEmpty else {
                return .failure(.badArguments("select needs option"))
            }
        }
        if action.verb == .append, (action.text ?? "").isEmpty {
            return .failure(.badArguments("append needs text"))
        }
        if let ms = action.ms, ms < 0 || ms > 10000 { return .failure(.badArguments("wait range")) }
        if let dy = action.dy, abs(dy) > 5000 { return .failure(.badArguments("scroll range")) }
        if let keys = action.keys {
            for k in keys where !knownKeys.contains(k.lowercased()) {
                return .failure(.unknownKey(k))
            }
        }
        if action.verb == .open, let name = action.text {
            if name.contains("://") || name.contains("\0") || name.hasPrefix("/") {
                return .failure(.badOpenTarget)
            }
        }
        return .success(())
    }
}
