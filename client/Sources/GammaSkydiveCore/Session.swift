import Foundation

public enum SessionStatus: String, Codable, Sendable {
    case idle, running, waitingConfirm = "waiting_confirm", paused, stopping, done, failed
}

public enum PauseReason: String, Codable, Sendable {
    case userInput = "user_input"
    case manual
    case sensitiveApp = "sensitive_app"
    case screenLocked = "screen_locked"
}

/// Session state and the stop token.
public final class SessionState: @unchecked Sendable {
    private let lock = NSLock()
    public let id: String
    public let task: String
    private var _notes = ""
    private var _step = 0
    private var _status: SessionStatus = .idle
    private var _history: [HistoryItem] = []
    private var _paused: PauseReason?
    private var _pausedAt: Double?
    private var _generation = UUID()

    public init(id: String, task: String) {
        self.id = id
        self.task = task
    }

    public static func newID() -> String {
        "s_" + UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8).lowercased()
    }

    public var notes: String {
        lock.lock(); defer { lock.unlock() }
        return _notes
    }

    public var step: Int {
        lock.lock(); defer { lock.unlock() }
        return _step
    }

    public var status: SessionStatus {
        lock.lock(); defer { lock.unlock() }
        return _status
    }

    public var paused: PauseReason? {
        lock.lock(); defer { lock.unlock() }
        return _paused
    }

    public var generation: UUID {
        lock.lock(); defer { lock.unlock() }
        return _generation
    }

    public var history: [HistoryItem] {
        lock.lock(); defer { lock.unlock() }
        return _history
    }

    public func isCurrent(_ token: UUID) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return token == _generation
    }

    public func set(status: SessionStatus) {
        lock.lock(); defer { lock.unlock() }
        _status = status
    }

    public func set(step: Int) {
        lock.lock(); defer { lock.unlock() }
        _step = step
    }

    public func set(notes: String) {
        lock.lock(); defer { lock.unlock() }
        _notes = String(notes.prefix(800))
    }

    public func pause(_ reason: PauseReason, at time: Double = .nan) {
        lock.lock(); defer { lock.unlock() }
        _paused = reason
        _pausedAt = time
        _status = .paused
    }

    public var pausedAt: Double? {
        lock.lock(); defer { lock.unlock() }
        return _pausedAt
    }

    /// A paused session resumes only after the user holds still for `hold` seconds
    /// and presses resume again, so a single stray input cannot hand control back.
    public func canResume(now: Double, hold: Double = 1.0) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard _status == .paused, let at = _pausedAt, !at.isNaN else { return false }
        return now - at >= hold
    }

    public func resume() {
        lock.lock(); defer { lock.unlock() }
        _paused = nil
        _pausedAt = nil
        if _status == .paused { _status = .running }
    }

    public func append(history item: HistoryItem, limit: Int = 8) {
        lock.lock(); defer { lock.unlock() }
        _history.append(item)
        if _history.count > limit { _history.removeFirst(_history.count - limit) }
    }

    /// Appends a note to the newest history entry, e.g. `NO EFFECT: ...`.
    /// Repeating the same note is a no-op so a settled frame cannot pile it up.
    public func annotateLastHistory(_ note: String) {
        lock.lock(); defer { lock.unlock() }
        guard var last = _history.popLast() else { return }
        if !last.r.contains(note) {
            last.r = last.r.isEmpty ? note : "\(last.r) | \(note)"
        }
        _history.append(last)
    }

    /// Rotates the stop token: queued work holding the old one must not run.
    @discardableResult
    public func stop() -> UUID {
        lock.lock(); defer { lock.unlock() }
        _generation = UUID()
        _status = .stopping
        _paused = nil
        _pausedAt = nil
        return _generation
    }
}
