import Foundation
import GammaSkydiveCore

func geometryChecks() {
    let retina = DisplayGeometry(id: 0, x: 0, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
    let m = Mapping(shotW: 1280, shotH: 831, display: retina)

    let size = Mapping.frameSize(widthPt: 1512, heightPt: 982, scale: 2, maxEdge: 1280)
    check.expectEqual(size.width, 1280, "capped width")
    check.expectEqual(size.height, 831, "capped height")

    let small = Mapping.frameSize(widthPt: 800, heightPt: 600, scale: 1, maxEdge: 1280)
    check.expectEqual(small.width, 800, "no upscale width")
    check.expectEqual(small.height, 600, "no upscale height")

    let g = m.toGlobal(640, 0)
    check.expectEqual(g.x, 756.6, "toGlobal x")
    check.expectEqual(g.y, 0.6, "toGlobal y")

    let clamped = m.toGlobal(-50, 5000)
    check.expectEqual(clamped.x, 0.6, "clamped x")
    check.expectEqual(clamped.y, 981.4, "clamped y")

    let p = m.toShot(756.6, 491.0)
    check.expectEqual(p?.x, 640, "toShot x")
    check.expectEqual(p?.y, 415, "toShot y")

    check.expectNil(m.toShot(-1, 10), "left of display")
    check.expectNil(m.toShot(10, 2000), "below display")

    let d = m.scaleDelta(40, 20)
    check.expect(abs(d.0 - 47.25) < 0.001, "scaleDelta x \(d.0)")
    check.expect(abs(d.1 - 23.63) < 0.01, "scaleDelta y \(d.1)")

    let secondary = DisplayGeometry(id: 1, x: 1512, y: 0, widthPt: 1512, heightPt: 982, scale: 2)
    let m2 = Mapping(shotW: 1280, shotH: 831, display: secondary)
    check.expectEqual(m2.toGlobal(0, 0).x, 1512.6, "secondary origin")
    check.expectEqual(m2.toShot(1512.6, 0.6)?.x, 0, "secondary round trip")
}
