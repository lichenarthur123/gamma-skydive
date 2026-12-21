import Foundation

public protocol Recorder: AnyObject {
    func append(_ record: StepRecord)
    func save(frame: Frame, elements: [String])
}

public final class NullRecorder: Recorder {
    public init() {}
    public func append(_ record: StepRecord) {}
    public func save(frame: Frame, elements: [String]) {}
}

/// Append-only JSONL recorder with one directory per session.
public final class JSONLRecorder: Recorder {
    public let sessionDir: URL
    private let stepsURL: URL
    private let framesDir: URL
    private let lock = NSLock()
    private let encoder: JSONEncoder
    private var handle: FileHandle?

    public init(root: String, session: String) throws {
        let fm = FileManager.default
        sessionDir = URL(fileURLWithPath: root.expandingTilde).appendingPathComponent(session)
        framesDir = sessionDir.appendingPathComponent("frames")
        stepsURL = sessionDir.appendingPathComponent("steps.jsonl")
        try fm.createDirectory(at: framesDir, withIntermediateDirectories: true)

        encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]

        if !fm.fileExists(atPath: stepsURL.path) {
            fm.createFile(atPath: stepsURL.path, contents: nil)
        }
        handle = try FileHandle(forWritingTo: stepsURL)
        handle?.seekToEndOfFile()
    }

    deinit {
        try? handle?.close()
    }

    public func append(_ record: StepRecord) {
        guard let data = try? encoder.encode(record) else { return }
        lock.lock(); defer { lock.unlock() }
        handle?.write(data)
        handle?.write(Data([0x0a]))
    }

    public func save(frame: Frame, elements: [String]) {
        let url = framesDir.appendingPathComponent("\(frame.id).jpg")
        try? frame.jpeg.write(to: url, options: .atomic)
        // The element table as sent on the wire, so a bench fixture can be
        // rebuilt from a real step without re-deriving it by hand.
        let lines = framesDir.appendingPathComponent("\(frame.id).elements.txt")
        try? elements.joined(separator: "\n").appending("\n")
            .write(to: lines, atomically: true, encoding: .utf8)
    }

    /// Reads back one session's records, oldest first.
    public static func replay(root: String, session: String) throws -> [StepRecord] {
        let url = URL(fileURLWithPath: root.expandingTilde)
            .appendingPathComponent(session)
            .appendingPathComponent("steps.jsonl")
        let text = try String(contentsOf: url, encoding: .utf8)
        let decoder = JSONDecoder()
        return text.split(separator: "\n").compactMap { line in
            try? decoder.decode(StepRecord.self, from: Data(line.utf8))
        }
    }

    public static func sessions(root: String) -> [String] {
        let url = URL(fileURLWithPath: root.expandingTilde)
        let items = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return items.filter { !$0.hasPrefix(".") }.sorted()
    }
}
