import CoreGraphics
import Foundation
import ImageIO
import GammaSkydiveCore

/// Deterministic blocky pattern JPEG; `dx`/`dy` shift the pattern content in
/// top-left frame pixels, matching the decoder's row order.
func driftTestJPEG(width: Int, height: Int, dx: Int, dy: Int) -> Data? {
    func pattern(_ x: Int, _ y: Int) -> UInt8 {
        let bx = UInt32(truncatingIfNeeded: x / 16)
        let by = UInt32(truncatingIfNeeded: y / 16)
        var h = (bx &* 73856093) ^ (by &* 19349663)
        h = h &* 2654435761
        return UInt8(30 + Int((h >> 24) % 200))
    }
    var pixels = [UInt8](repeating: 128, count: width * height)
    for y in 0..<height {
        for x in 0..<width {
            let cx = x - dx
            let cy = y - dy
            if cx >= 0, cx < width, cy >= 0, cy < height {
                pixels[y * width + x] = pattern(cx, cy)
            }
        }
    }
    guard let provider = CGDataProvider(data: Data(pixels) as CFData),
          let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                              bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                              bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                              provider: provider, decode: nil, shouldInterpolate: false,
                              intent: .defaultIntent)
    else { return nil }
    let output = CFDataCreateMutable(nil, 0)!
    guard let destination = CGImageDestinationCreateWithData(
        output, "public.jpeg" as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image,
                               [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
}

func driftChecks() {
    let width = 160, height = 120
    var seed: UInt32 = 0x1234_5678
    var base = [UInt8](repeating: 0, count: width * height)
    for i in 0..<base.count {
        seed = seed &* 1664525 &+ 1013904223
        base[i] = UInt8((seed >> 24) & 0xFF)
    }
    let old = DriftCompensator.GrayImage(width: width, height: height, pixels: base)

    func shifted(_ dx: Int, _ dy: Int) -> DriftCompensator.GrayImage {
        var out = [UInt8](repeating: 128, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let sx = x - dx, sy = y - dy
                if sx >= 0, sx < width, sy >= 0, sy < height {
                    out[y * width + x] = base[sy * width + sx]
                }
            }
        }
        return DriftCompensator.GrayImage(width: width, height: height, pixels: out)
    }

    do {
        let moved = shifted(12, -7)
        let result = DriftCompensator.match(from: old, to: moved, maxShiftX: 40, maxShiftY: 40)
        if case .match(let estimate) = result {
            check.expectEqual(estimate.dx, 12, "drift exact dx")
            check.expectEqual(estimate.dy, -7, "drift exact dy")
            check.expect(estimate.bestCost < 1e-6, "drift shifted match is exact")
            check.expect(estimate.confidence > 0.8, "drift shifted match is confident")
            check.expect(estimate.texture > 1, "drift textured image score")
        } else {
            check.expect(false, "drift shifted pattern should match, got \(result)")
        }
    }

    do {
        let result = DriftCompensator.match(from: old, to: old, maxShiftX: 40, maxShiftY: 40)
        if case .rejected(let estimate) = result {
            check.expectEqual(estimate.dx, 0, "drift static dx")
            check.expectEqual(estimate.dy, 0, "drift static dy")
            check.expectEqual(estimate.bestCost, estimate.zeroCost, "drift static costs equal")
            check.expect(!estimate.improvesOverZero, "drift static is not confident")
        } else {
            check.expect(false, "drift static image should be rejected, got \(result)")
        }
    }

    do {
        let flat = DriftCompensator.GrayImage(width: width, height: height,
                                              pixels: [UInt8](repeating: 128, count: width * height))
        let result = DriftCompensator.match(from: flat, to: flat, maxShiftX: 40, maxShiftY: 40)
        if case .lowTexture(let texture) = result {
            check.expect(texture < 1, "drift low texture score")
        } else {
            check.expect(false, "drift flat image should be low texture, got \(result)")
        }
    }

    do {
        let small = DriftCompensator.GrayImage(width: 80, height: 60,
                                               pixels: [UInt8](repeating: 10, count: 80 * 60))
        check.expectEqual(DriftCompensator.match(from: old, to: small,
                                                 maxShiftX: 20, maxShiftY: 20),
                          DriftCompensator.MatchResult.unusable,
                          "drift size mismatch unusable")
    }

    do {
        let drag = try? LineParser.parse("drag 100 200 300 350 400 500").get()
        if let drag {
            let out = DriftCompensator.shifted(drag, dx: 50, dy: -20, width: 500, height: 400)
            check.expectEqual(out?.target, .point(Point(150, 180)), "drift drag start shifted")
            check.expectEqual(out?.via, [Point(350, 330)], "drift drag via shifted")
            check.expectEqual(out?.to, Point(450, 399), "drift drag end clamped")
            check.expectEqual(out?.line, "drag 150 180 350 330 450 399", "drift drag line shifted")
        } else {
            check.expect(false, "drift drag parse failed")
        }
        if let drag = try? LineParser.parse("drag 10 10 20 20").get(),
           let out = DriftCompensator.shifted(drag, dx: -50, dy: -50, width: 1280, height: 800)
        {
            check.expectEqual(out.target, .point(Point(0, 0)), "drift clamp origin")
            check.expectEqual(out.to, Point(0, 0), "drift clamp end origin")
        } else {
            check.expect(false, "drift clamp drag failed")
        }
        if let click = try? LineParser.parse("click 1270 790").get(),
           let out = DriftCompensator.shifted(click, dx: 500, dy: 500, width: 1280, height: 800)
        {
            check.expectEqual(out.target, .point(Point(1279, 799)), "drift clamp max edge")
        } else {
            check.expect(false, "drift clamp click failed")
        }
        let elementClick = try? LineParser.parse("click #1").get()
        check.expectNil(elementClick.flatMap {
            DriftCompensator.shifted($0, dx: 10, dy: 10, width: 1280, height: 800)
        }, "drift leaves element click alone")
        let press = try? LineParser.parse("press enter").get()
        check.expectNil(press.flatMap {
            DriftCompensator.shifted($0, dx: 10, dy: 10, width: 1280, height: 800)
        }, "drift leaves press alone")
        check.expect(!DriftCompensator.hasScreenCoordinates(Action(verb: .wait, ms: 100)),
                     "drift wait has no coordinates")
        check.expect(DriftCompensator.hasScreenCoordinates(Action(verb: .click, target: .point(Point(1, 2)))),
                     "drift coordinate click detected")
    }

    do {
        check.expectNil(DriftCompensator.grayImage(fromJPEG: Data([0xFF, 0xD8, 0x00])),
                        "drift invalid jpeg rejected")
        guard let oldJPEG = driftTestJPEG(width: 640, height: 400, dx: 0, dy: 0),
              let newJPEG = driftTestJPEG(width: 640, height: 400, dx: 28, dy: -14)
        else {
            check.expect(false, "drift pattern jpeg encoding failed")
            return
        }
        let applied = DriftCompensator.compensate(
            oldJPEG: oldJPEG, newJPEG: newJPEG,
            frameWidth: 640, frameHeight: 400, newWidth: 640, newHeight: 400, maxShiftPx: 100)
        if case .applied(let dx, let dy, let confidence) = applied {
            check.expect(abs(dx - 28) <= 1, "drift jpeg dx (got \(dx))")
            check.expect(abs(dy + 14) <= 1, "drift jpeg dy (got \(dy))")
            check.expect(confidence > 0.5, "drift jpeg confidence")
        } else {
            check.expect(false, "drift jpeg shifted pattern should apply, got \(applied)")
        }
        check.expectEqual(DriftCompensator.compensate(
            oldJPEG: oldJPEG, newJPEG: oldJPEG,
            frameWidth: 640, frameHeight: 400, newWidth: 640, newHeight: 400, maxShiftPx: 100),
                          .skipped(reason: "below_min"), "drift static jpeg skipped")
        check.expectEqual(DriftCompensator.compensate(
            oldJPEG: oldJPEG, newJPEG: newJPEG,
            frameWidth: 640, frameHeight: 400, newWidth: 641, newHeight: 400, maxShiftPx: 100),
                          .skipped(reason: "size_mismatch"), "drift size mismatch skipped")
        if let tinyJPEG = driftTestJPEG(width: 640, height: 400, dx: 4, dy: 0) {
            check.expectEqual(DriftCompensator.compensate(
                oldJPEG: oldJPEG, newJPEG: tinyJPEG,
                frameWidth: 640, frameHeight: 400, newWidth: 640, newHeight: 400, maxShiftPx: 100),
                              .skipped(reason: "below_min"), "drift below min skipped")
        } else {
            check.expect(false, "drift tiny shift jpeg failed")
        }
    }
}
