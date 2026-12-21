import Foundation

/// One encoded screen frame, ready for the wire.
public struct Frame: Sendable {
    public var seq: UInt32
    public var ts: Double
    public var width: Int
    public var height: Int
    public var display: DisplayGeometry
    /// Changed region in frame pixels. `[]` marks a heartbeat, `nil` unknown.
    public var changedRect: [Int]?
    public var heartbeat: Bool
    public var jpeg: Data
    public var hash: String
    /// Cursor position in frame pixels, when known.
    public var cursor: [Int]?

    public init(seq: UInt32, ts: Double, width: Int, height: Int, display: DisplayGeometry,
                changedRect: [Int]?, heartbeat: Bool, jpeg: Data, hash: String, cursor: [Int]? = nil)
    {
        self.seq = seq
        self.ts = ts
        self.width = width
        self.height = height
        self.display = display
        self.changedRect = changedRect
        self.heartbeat = heartbeat
        self.jpeg = jpeg
        self.hash = hash
        self.cursor = cursor
    }

    public var id: String { "f_\(seq)" }

    public var mapping: Mapping { Mapping(shotW: width, shotH: height, display: display) }

    public var imageMeta: [String: Any] {
        ["w": width, "h": height, "format": "jpeg", "q": 70]
    }
}

/// FNV-1a over the encoded bytes: cheap content fingerprint for no-progress checks.
public enum FrameHash {
    public static func of(_ data: Data) -> String {
        var h: UInt64 = 0xcbf2_9ce4_8422_2325
        data.withUnsafeBytes { raw in
            for b in raw {
                h ^= UInt64(b)
                h = h &* 0x1000_0000_01b3
            }
        }
        return String(h, radix: 16)
    }
}
