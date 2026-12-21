import Foundation

/// A display in Quartz global points: origin at the main display's top-left,
/// Y down, secondary displays offset by their bounds origin.
public struct DisplayGeometry: Equatable, Sendable, Codable {
    public var id: UInt32
    public var x: Double
    public var y: Double
    public var widthPt: Double
    public var heightPt: Double
    public var scale: Double

    public init(id: UInt32, x: Double, y: Double, widthPt: Double, heightPt: Double, scale: Double) {
        self.id = id
        self.x = x
        self.y = y
        self.widthPt = widthPt
        self.heightPt = heightPt
        self.scale = scale
    }

    public func contains(_ gx: Double, _ gy: Double) -> Bool {
        gx >= x && gx < x + widthPt && gy >= y && gy < y + heightPt
    }
}

/// Screenshot pixels <-> Quartz global points.
public struct Mapping: Equatable, Sendable {
    public var shotW: Int
    public var shotH: Int
    public var display: DisplayGeometry

    public init(shotW: Int, shotH: Int, display: DisplayGeometry) {
        self.shotW = max(1, shotW)
        self.shotH = max(1, shotH)
        self.display = display
    }

    /// Encoded frame size for a display, long edge capped at `maxEdge` pixels.
    public static func frameSize(widthPt: Double, heightPt: Double, scale: Double, maxEdge: Int) -> (width: Int, height: Int) {
        let pw = max(1, widthPt * scale)
        let ph = max(1, heightPt * scale)
        let long = max(pw, ph)
        let k = long > Double(maxEdge) ? Double(maxEdge) / long : 1.0
        return (max(1, Int((pw * k).rounded())), max(1, Int((ph * k).rounded())))
    }

    /// Frame pixel (center of the pixel) to a global point.
    public func toGlobal(_ x: Double, _ y: Double) -> (x: Double, y: Double) {
        let cx = min(max(x, 0), Double(shotW - 1))
        let cy = min(max(y, 0), Double(shotH - 1))
        let gx = display.x + (cx + 0.5) * display.widthPt / Double(shotW)
        let gy = display.y + (cy + 0.5) * display.heightPt / Double(shotH)
        return ((gx * 10).rounded() / 10, (gy * 10).rounded() / 10)
    }

    /// Global point -> frame pixel, or nil if outside this display.
    public func toShot(_ gx: Double, _ gy: Double) -> (x: Int, y: Int)? {
        let lx = gx - display.x
        let ly = gy - display.y
        guard lx >= 0, lx < display.widthPt, ly >= 0, ly < display.heightPt else { return nil }
        return (Int(lx * Double(shotW) / display.widthPt), Int(ly * Double(shotH) / display.heightPt))
    }

    public func scaleDelta(_ dx: Double, _ dy: Double) -> (Double, Double) {
        (dx * display.widthPt / Double(shotW), dy * display.heightPt / Double(shotH))
    }
}
