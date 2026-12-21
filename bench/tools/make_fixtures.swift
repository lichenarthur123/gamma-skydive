// Draws the synthetic stepbench fixtures so they can be regenerated and reviewed.
// Usage: swift bench/tools/make_fixtures.swift bench/stepbench/fixtures
import AppKit
import Foundation

let W = 1280
let H = 800
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath
try! FileManager.default.createDirectory(atPath: out, withIntermediateDirectories: true)

func fill(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: NSColor, radius: Double = 0) {
    let r = NSRect(x: x, y: Double(H) - y - h, width: w, height: h)
    color.setFill()
    if radius > 0 {
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).fill()
    } else {
        NSBezierPath(rect: r).fill()
    }
}

func stroke(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ color: NSColor, radius: Double = 0) {
    let r = NSRect(x: x, y: Double(H) - y - h, width: w, height: h)
    let path = radius > 0 ? NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius) : NSBezierPath(rect: r)
    color.setStroke()
    path.lineWidth = 1
    path.stroke()
}

func text(_ s: String, _ x: Double, _ y: Double, size: Double = 15,
          weight: NSFont.Weight = .regular, color: NSColor = .black, align: NSTextAlignment = .left,
          width: Double = 600) {
    let font = NSFont.systemFont(ofSize: size, weight: weight)
    let para = NSMutableParagraphStyle()
    para.alignment = align
    let attrs: [NSAttributedString.Key: Any] = [
        .font: font, .foregroundColor: color, .paragraphStyle: para,
    ]
    let h = font.ascender - font.descender + 2
    let r = NSRect(x: x, y: Double(H) - y - h, width: width, height: h)
    (s as NSString).draw(in: r, withAttributes: attrs)
}

func window(_ title: String) {
    fill(0, 0, Double(W), Double(H), NSColor(calibratedWhite: 0.93, alpha: 1))
    fill(40, 40, 1200, 720, .white, radius: 10)
    fill(40, 40, 1200, 40, NSColor(calibratedWhite: 0.90, alpha: 1), radius: 10)
    fill(40, 60, 1200, 20, NSColor(calibratedWhite: 0.90, alpha: 1))
    for (i, c) in [NSColor(calibratedRed: 1, green: 0.37, blue: 0.34, alpha: 1),
                   NSColor(calibratedRed: 1, green: 0.74, blue: 0.18, alpha: 1),
                   NSColor(calibratedRed: 0.15, green: 0.79, blue: 0.25, alpha: 1)].enumerated() {
        let d = 12.0
        fill(60 + Double(i) * 20, 54, d, d, c, radius: d / 2)
    }
    text(title, 360, 51, size: 14, weight: .medium, color: NSColor(calibratedWhite: 0.25, alpha: 1),
         align: .center, width: 560)
}

func writeJPEG(_ rep: NSBitmapImageRep, _ name: String) {
    guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else {
        fatalError("encode failed")
    }
    try! data.write(to: URL(fileURLWithPath: "\(out)/\(name)"))
    print("wrote \(name) \(data.count) bytes")
}

func image(_ draw: () -> Void) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: W, pixelsHigh: H,
                               bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                               isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    draw()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

// 1. save
writeJPEG(image {
    window("周报 - 笔记")
    fill(70, 92, 1140, 50, NSColor(calibratedWhite: 0.97, alpha: 1))
    fill(770, 62, 100, 32, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1), radius: 6)
    text("保存", 770, 69, size: 14, weight: .medium, color: .white, align: .center, width: 100)
    text("标题", 140, 110, size: 14, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    fill(220, 100, 360, 40, .white, radius: 5)
    stroke(220, 100, 360, 40, NSColor(calibratedWhite: 0.75, alpha: 1), radius: 5)
    text("周报", 232, 111, size: 15)
    fill(120, 170, 1040, 550, NSColor(calibratedWhite: 0.99, alpha: 1))
    stroke(120, 170, 1040, 550, NSColor(calibratedWhite: 0.88, alpha: 1))
    text("本周工作", 150, 196, size: 20, weight: .semibold)
    text("1. 完成服务端联调，首动作延迟稳定在 0.5 s 左右。", 150, 236, size: 15,
         color: NSColor(calibratedWhite: 0.25, alpha: 1))
    text("2. 客户端 dry_run 全链路复跑，元素表与快照一致。", 150, 268, size: 15,
         color: NSColor(calibratedWhite: 0.25, alpha: 1))
    text("3. 下周计划：补齐基准用例，固定回归口径。", 150, 300, size: 15,
         color: NSColor(calibratedWhite: 0.25, alpha: 1))
}, "notes-save.jpg")

// 2. amount
writeJPEG(image {
    window("记账 - 笔记")
    fill(70, 92, 1140, 50, NSColor(calibratedWhite: 0.97, alpha: 1))
    text("新建支出", 140, 108, size: 18, weight: .semibold)
    text("金额", 180, 190, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(220, 184, 160, 32, .white, radius: 5)
    stroke(220, 184, 160, 32, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1), radius: 5)
    fill(226, 188, 2, 24, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1))
    text("类别", 180, 250, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(220, 244, 260, 32, .white, radius: 5)
    stroke(220, 244, 260, 32, NSColor(calibratedWhite: 0.78, alpha: 1), radius: 5)
    text("餐饮", 232, 251, size: 15)
    text("备注", 180, 310, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(220, 304, 520, 32, .white, radius: 5)
    stroke(220, 304, 520, 32, NSColor(calibratedWhite: 0.78, alpha: 1), radius: 5)
    fill(220, 380, 100, 34, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1), radius: 6)
    text("保存", 220, 388, size: 14, weight: .medium, color: .white, align: .center, width: 100)
}, "notes-amount.jpg")

// 3. weekly
writeJPEG(image {
    window("周期设置 - 笔记")
    fill(70, 92, 1140, 50, NSColor(calibratedWhite: 0.97, alpha: 1))
    text("重复设置", 140, 106, size: 18, weight: .semibold)
    text("名称", 300, 210, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(560, 204, 360, 32, .white, radius: 5)
    stroke(560, 204, 360, 32, NSColor(calibratedWhite: 0.78, alpha: 1), radius: 5)
    text("周报提醒", 572, 211, size: 15)
    text("金额", 300, 250, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(560, 244, 360, 32, .white, radius: 5)
    stroke(560, 244, 360, 32, NSColor(calibratedWhite: 0.78, alpha: 1), radius: 5)
    text("0", 572, 251, size: 15)
    text("周期", 420, 290, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    fill(560, 284, 160, 32, .white, radius: 5)
    stroke(560, 284, 160, 32, NSColor(calibratedWhite: 0.6, alpha: 1), radius: 5)
    text("每天", 572, 291, size: 15)
    let chevron = NSBezierPath()
    chevron.move(to: NSPoint(x: 692, y: Double(H) - 303))
    chevron.line(to: NSPoint(x: 698, y: Double(H) - 297))
    chevron.line(to: NSPoint(x: 704, y: Double(H) - 303))
    NSColor(calibratedWhite: 0.4, alpha: 1).setStroke()
    chevron.lineWidth = 1.5
    chevron.stroke()
    text("下一次提醒：明天 09:00", 300, 340, size: 14, color: NSColor(calibratedWhite: 0.45, alpha: 1))
}, "notes-weekly.jpg")

// 4. canvas close
writeJPEG(image {
    fill(0, 0, Double(W), Double(H), NSColor(calibratedWhite: 0.16, alpha: 1))
    fill(40, 40, 1200, 720, NSColor(calibratedWhite: 0.98, alpha: 1), radius: 4)
    fill(40, 40, 1200, 36, NSColor(calibratedWhite: 0.90, alpha: 1))
    text("预览 - 画布", 400, 48, size: 14, weight: .medium, color: NSColor(calibratedWhite: 0.25, alpha: 1),
         align: .center, width: 480)
    fill(200, 160, 880, 500, NSColor(calibratedWhite: 0.94, alpha: 1))
    for (i, s) in [120.0, 180.0, 240.0].enumerated() {
        fill(280 + Double(i) * 220, 260 + Double(i) * 40, s, s,
             NSColor(calibratedRed: 0.55, green: 0.72, blue: 0.86, alpha: 1), radius: 12)
    }
    let x = NSBezierPath()
    x.move(to: NSPoint(x: 1186, y: Double(H) - 26))
    x.line(to: NSPoint(x: 1214, y: Double(H) - 54))
    x.move(to: NSPoint(x: 1214, y: Double(H) - 26))
    x.line(to: NSPoint(x: 1186, y: Double(H) - 54))
    NSColor(calibratedWhite: 0.25, alpha: 1).setStroke()
    x.lineWidth = 3
    x.stroke()
}, "canvas-close.jpg")
