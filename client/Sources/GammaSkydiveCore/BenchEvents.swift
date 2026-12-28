import CoreFoundation
import Foundation

/// Turns arena event-log JSONL lines into one short, game-agnostic observation
/// note per loop step. Core knows only generic event vocabulary and scalar
/// fields; no per-game rules live here. Contract: `docs/bench.md` §3.2/§3.3.
public enum BenchEvents {
    public static let maxEventsPerBatch = 6
    public static let maxMergedLength = 300
    public static let maxSummaryLength = 80
    public static let maxDetailFields = 4

    private static let ignoredKeys: Set<String> = ["type", "kind", "data", "t", "ts", "time", "timestamp"]

    /// Resolves a manifest `event_log` path: expands `$VAR` / `${VAR}` from
    /// `environment` (unknown names stay literal), then `~` / `~/...`, then
    /// resolves relative paths against the manifest directory.
    public static func resolveLogPath(_ raw: String, manifestDirectory: String,
                                      environment: [String: String] = ProcessInfo.processInfo.environment) -> String
    {
        var path = expandVariables(raw.trimmingCharacters(in: .whitespacesAndNewlines),
                                   environment: environment)
        guard !path.isEmpty else { return "" }
        if path == "~" || path.hasPrefix("~/") {
            let home = environment["HOME"].flatMap { $0.isEmpty ? nil : $0 }
                ?? FileManager.default.homeDirectoryForCurrentUser.path
            path = home + path.dropFirst()
        }
        if !path.hasPrefix("/") && !manifestDirectory.isEmpty {
            path = (manifestDirectory as NSString).appendingPathComponent(path)
        }
        return (path as NSString).standardizingPath
    }

    /// One JSONL line to one short Chinese summary. Returns nil for blank
    /// lines, invalid JSON, non-object JSON, or objects without `type`/`kind`.
    public static func describe(line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        guard let rootAny = try? JSONSerialization.jsonObject(with: Data(trimmed.utf8), options: []),
              let root = rootAny as? [String: Any] else { return nil }
        let rawType = (root["type"] as? String) ?? (root["kind"] as? String)
        guard let rawType else { return nil }
        let label = rawType.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else { return nil }
        let data = (root["data"] as? [String: Any]) ?? [:]
        let event = Event(type: label.lowercased(), label: label, data: data, root: root)

        let summary: String
        switch event.type {
        case "splash":
            summary = event.text("lives").map { "落水，剩余生命 \($0)" } ?? "落水"
        case "fish":
            let got = event.text("got") ?? event.text("count")
            if let got {
                if let total = event.text("total") ?? event.text("of") {
                    summary = "吃到鱼（\(got)/\(total)）"
                } else {
                    summary = "吃到鱼（累计 \(got)）"
                }
            } else {
                summary = "吃到鱼"
            }
        case "undo":
            summary = event.text("ink").map { "已撤销上一笔，剩余墨水 \($0)" } ?? "已撤销上一笔"
        case "erase":
            summary = event.text("ink").map { "已擦除一笔，剩余墨水 \($0)" } ?? "已擦除一笔"
        case "ink":
            let value = event.text("ink") ?? event.text("value") ?? event.text("amount")
                ?? event.text("left") ?? event.text("remaining")
            summary = value.map { "剩余墨水 \($0)" } ?? "墨水变化"
        case "stroke":
            let details: [String?] = [
                event.text("n").map { "点数 \($0)" },
                event.text("len").map { "长度 \($0)" },
                event.text("ink").map { "墨水 \($0)" },
            ]
            summary = withDetails("完成一笔", details)
        case "end":
            var details: [String?] = []
            if let win = event.bool("win") { details.append(win ? "过关" : "未过关") }
            if let why = event.text("why") { details.append("原因 \(why)") }
            if let score = event.text("score") { details.append("得分 \(score)") }
            summary = withDetails("游戏结束", details)
        default:
            let fields = event.scalarFields()
            if fields.isEmpty {
                summary = label
            } else {
                let pairs = fields.prefix(maxDetailFields).map { "\($0.key)=\($0.value)" }
                summary = "\(label)（\(pairs.joined(separator: "，"))）"
            }
        }
        return truncate(summary, to: maxSummaryLength)
    }

    /// Merges a batch of summaries into one `游戏事件：…` note. Keeps at most
    /// the newest `maxEventsPerBatch` events and drops oldest whole events
    /// until the merged text fits `maxMergedLength`.
    public static func merge(_ events: [String]) -> String? {
        let cleaned = events.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return nil }
        var kept = Array(cleaned.suffix(maxEventsPerBatch))
        let prefix = "游戏事件："
        func render(_ list: [String]) -> String {
            prefix + list.joined(separator: "；")
        }
        while kept.count > 1 && render(kept).count > maxMergedLength {
            kept.removeFirst()
        }
        let joined = render(kept)
        if joined.count > maxMergedLength {
            return truncate(joined, to: maxMergedLength, ellipsis: "…")
        }
        return joined
    }

    private struct Event {
        let type: String
        let label: String
        let data: [String: Any]
        let root: [String: Any]

        func raw(_ key: String) -> Any? {
            if let value = data[key], !(value is NSNull) { return value }
            if !ignoredKeys.contains(key), let value = root[key], !(value is NSNull) {
                return value
            }
            return nil
        }

        func text(_ key: String) -> String? {
            raw(key).flatMap(scalarText)
        }

        func bool(_ key: String) -> Bool? {
            guard let value = raw(key) else { return nil }
            if let number = value as? NSNumber, CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue
            }
            if let text = value as? String {
                switch text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
                case "true", "yes", "1": return true
                case "false", "no", "0": return false
                default: return nil
                }
            }
            if let number = value as? NSNumber { return number.doubleValue != 0 }
            return nil
        }

        /// Scalar fields from `data` (or top level when `data` is absent),
        /// sorted by key for a deterministic summary.
        func scalarFields() -> [(key: String, value: String)] {
            var merged: [String: Any] = [:]
            for (key, value) in root where !ignoredKeys.contains(key) {
                merged[key] = value
            }
            for (key, value) in data where !ignoredKeys.contains(key) {
                merged[key] = value
            }
            return merged.compactMap { key, value in
                scalarText(value).map { (key, $0) }
            }.sorted { $0.key < $1.key }
        }
    }

    private static func scalarText(_ value: Any) -> String? {
        if value is NSNull { return nil }
        if let text = value as? String {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let number = value as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? "true" : "false"
            }
            let d = number.doubleValue
            guard d.isFinite else { return nil }
            if d == d.rounded(), abs(d) < 1e15 { return String(number.int64Value) }
            return String(format: "%g", d)
        }
        return nil
    }

    private static func withDetails(_ head: String, _ details: [String?]) -> String {
        let parts = details.compactMap { $0 }.filter { !$0.isEmpty }
        guard !parts.isEmpty else { return head }
        return head + "（" + parts.joined(separator: "，") + "）"
    }

    private static func truncate(_ text: String, to limit: Int, ellipsis: String = "…") -> String {
        guard text.count > limit, limit > ellipsis.count else { return text }
        return String(text.prefix(limit - ellipsis.count)) + ellipsis
    }

    private static func expandVariables(_ raw: String, environment: [String: String]) -> String {
        guard raw.contains("$") else { return raw }
        var out = ""
        var rest = raw[...]
        while let dollar = rest.firstIndex(of: "$") {
            out += rest[rest.startIndex..<dollar]
            let after = rest.index(after: dollar)
            var name = ""
            var cursor = after
            if after < rest.endIndex, rest[after] == "{" {
                let start = rest.index(after: after)
                if let close = rest[start...].firstIndex(of: "}") {
                    name = String(rest[start..<close])
                    cursor = rest.index(after: close)
                }
            } else {
                while cursor < rest.endIndex {
                    let ch = rest[cursor]
                    if ch.isLetter || ch.isNumber || ch == "_" {
                        name.append(ch)
                        cursor = rest.index(after: cursor)
                    } else {
                        break
                    }
                }
            }
            if !name.isEmpty, let value = environment[name] {
                out += value
                rest = rest[cursor...]
            } else {
                out.append("$")
                rest = rest[after...]
            }
        }
        out += rest
        return out
    }
}

/// Incrementally tails an arena event-log JSONL file by byte offset. Complete
/// lines are returned once their newline arrives; a trailing partial line is
/// buffered until the next poll. Truncation or file recreation resets the
/// offset. Contract: `docs/bench.md` §3.2/§3.3.
public final class BenchEventLog: @unchecked Sendable {
    public let path: String
    private let lock = NSLock()
    private var offset: UInt64 = 0
    private var pending = Data()
    private var inode: UInt64?

    public init(path: String) {
        self.path = path
    }

    /// Drops buffered bytes and starts again from the beginning of the file.
    public func reset() {
        lock.lock(); defer { lock.unlock() }
        offset = 0
        pending = Data()
        inode = nil
    }

    /// Skips everything already written, so only events logged afterwards are
    /// returned by `nextLines()`. A missing file starts at offset 0.
    public func seekToEnd() {
        lock.lock(); defer { lock.unlock() }
        pending = Data()
        if let info = fileInfo() {
            offset = info.size
            inode = info.inode
        } else {
            offset = 0
            inode = nil
        }
    }

    /// Returns complete non-empty lines added since the last call.
    public func nextLines() -> [String] {
        lock.lock(); defer { lock.unlock() }
        guard let info = fileInfo() else {
            offset = 0
            pending = Data()
            inode = nil
            return []
        }
        if info.size < offset || (inode != nil && info.inode != nil && info.inode != inode) {
            offset = 0
            pending = Data()
        }
        if let newInode = info.inode { inode = newInode }
        guard info.size > offset else { return [] }
        guard let handle = try? FileHandle(forReadingFrom: URL(fileURLWithPath: path)) else {
            return []
        }
        defer { try? handle.close() }
        let chunk: Data
        do {
            try handle.seek(toOffset: offset)
            guard let data = try handle.readToEnd(), !data.isEmpty else { return [] }
            chunk = data
        } catch {
            return []
        }
        offset += UInt64(chunk.count)
        pending.append(chunk)
        return drainLocked()
    }

    private func fileInfo() -> (size: UInt64, inode: UInt64?)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: path) else {
            return nil
        }
        let size = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
        return (size, inode)
    }

    private func drainLocked() -> [String] {
        var lines: [String] = []
        while let newline = pending.firstIndex(of: 0x0A) {
            let lineData = pending.subdata(in: pending.startIndex..<newline)
            pending.removeSubrange(pending.startIndex...newline)
            var line = String(decoding: lineData, as: UTF8.self)
            if line.hasSuffix("\r") { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { lines.append(trimmed) }
        }
        return lines
    }
}
