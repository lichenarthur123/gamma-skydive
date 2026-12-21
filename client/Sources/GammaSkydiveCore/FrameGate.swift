import Foundation

/// Cheap change detection: a dense 256 x 160 luma sample grid per frame.
/// A frame counts as changed when any point moves by more than `threshold`.
/// Returns the changed region in frame pixels. Pure.
public struct FrameGate: Sendable {
    public static let cols = 256
    public static let rows = 160

    public var threshold: Int
    private var last: [UInt8]?

    public init(threshold: Int = 6) {
        self.threshold = threshold
    }

    /// Sample a luma grid from 32-bit BGRA (or RGBA) pixels.
    public static func grid(bytes: UnsafeRawPointer, width: Int, height: Int, bytesPerRow: Int) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: cols * rows)
        guard width > 0, height > 0 else { return out }
        let p = bytes.assumingMemoryBound(to: UInt8.self)
        var xs = [Int](repeating: 0, count: cols)
        for c in 0..<cols {
            xs[c] = min(width - 1, (c * width + width / 2) / cols) * 4
        }
        for r in 0..<rows {
            let row = p + min(height - 1, (r * height + height / 2) / rows) * bytesPerRow
            for c in 0..<cols {
                let o = xs[c]
                out[r * cols + c] = UInt8((Int(row[o]) * 29 + Int(row[o + 1]) * 150 + Int(row[o + 2]) * 77) >> 8)
            }
        }
        return out
    }

    /// Feed a grid; returns nil when unchanged, else the changed rect
    /// `[x, y, w, h]` in a `width` x `height` frame.
    public mutating func feed(_ grid: [UInt8], width: Int, height: Int) -> [Int]? {
        guard grid.count == Self.cols * Self.rows else { return nil }
        guard let prev = last else {
            last = grid
            return [0, 0, width, height]
        }
        var minC = Int.max, minR = Int.max, maxC = -1, maxR = -1
        for i in 0..<grid.count where abs(Int(grid[i]) - Int(prev[i])) > threshold {
            let r = i / Self.cols
            let c = i % Self.cols
            minC = min(minC, c)
            maxC = max(maxC, c)
            minR = min(minR, r)
            maxR = max(maxR, r)
        }
        guard maxC >= 0 else { return nil }
        last = grid
        let cw = Double(width) / Double(Self.cols)
        let rh = Double(height) / Double(Self.rows)
        let x = Int(Double(minC) * cw)
        let y = Int(Double(minR) * rh)
        return [x, y, Int(Double(maxC + 1) * cw) - x, Int(Double(maxR + 1) * rh) - y]
    }

    public mutating func reset() {
        last = nil
    }
}
