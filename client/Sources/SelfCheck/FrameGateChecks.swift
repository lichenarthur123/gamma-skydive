import Foundation
import GammaSkydiveCore

func frameGateChecks() {
    let width = 1280
    let height = 800

    func grid(_ value: UInt8 = 100) -> [UInt8] {
        [UInt8](repeating: value, count: FrameGate.cols * FrameGate.rows)
    }

    var gate = FrameGate()
    check.expectEqual(gate.feed(grid(), width: width, height: height), [0, 0, width, height] as [Int]?, "first frame")
    check.expectNil(gate.feed(grid(), width: width, height: height), "unchanged")

    var small = FrameGate(threshold: 6)
    _ = small.feed(grid(), width: width, height: height)
    var below = grid()
    below[20 * FrameGate.cols + 10] = 106
    check.expectNil(small.feed(below, width: width, height: height), "delta at threshold")

    var above = grid()
    above[20 * FrameGate.cols + 10] = 107
    check.expectEqual(small.feed(above, width: width, height: height), [50, 100, 5, 5] as [Int]?, "single cell rect")

    var wide = FrameGate(threshold: 6)
    _ = wide.feed(grid(), width: width, height: height)
    var two = grid()
    two[10 * FrameGate.cols + 5] = 200
    two[30 * FrameGate.cols + 100] = 0
    check.expectEqual(wide.feed(two, width: width, height: height), [25, 50, 480, 105] as [Int]?, "bounding rect")

    wide.reset()
    check.expectEqual(wide.feed(grid(), width: width, height: height), [0, 0, width, height] as [Int]?, "after reset")

    var guarded = FrameGate()
    check.expectNil(guarded.feed([1, 2, 3], width: width, height: height), "bad grid size")

    var bytes = [UInt8](repeating: 0, count: 64 * 64 * 4)
    for i in 0..<(64 * 64) { bytes[i * 4 + 1] = 255 }
    let luma = bytes.withUnsafeBytes { raw in
        FrameGate.grid(bytes: raw.baseAddress!, width: 64, height: 64, bytesPerRow: 64 * 4)
    }
    check.expectEqual(luma.count, FrameGate.cols * FrameGate.rows, "grid size")
    check.expectEqual(luma[0], 149, "green luma")
}
