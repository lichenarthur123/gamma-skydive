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

func card(_ x: Double, _ y: Double, _ w: Double, _ h: Double, radius: Double = 8) {
    fill(x, y, w, h, .white, radius: radius)
    stroke(x, y, w, h, NSColor(calibratedWhite: 0.82, alpha: 1), radius: radius)
}

func uiButton(_ title: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
              primary: Bool = false, disabled: Bool = false, dark: Bool = false) {
    let bg: NSColor
    let fg: NSColor
    if disabled {
        bg = NSColor(calibratedWhite: 0.86, alpha: 1)
        fg = NSColor(calibratedWhite: 0.56, alpha: 1)
    } else if primary {
        bg = NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
        fg = .white
    } else if dark {
        bg = NSColor(calibratedWhite: 0.22, alpha: 1)
        fg = .white
    } else {
        bg = NSColor(calibratedWhite: 0.95, alpha: 1)
        fg = NSColor(calibratedWhite: 0.15, alpha: 1)
    }
    fill(x, y, w, h, bg, radius: 6)
    if !primary && !disabled && !dark {
        stroke(x, y, w, h, NSColor(calibratedWhite: 0.78, alpha: 1), radius: 6)
    }
    let font = NSFont.systemFont(ofSize: 14, weight: .medium)
    let th = font.ascender - font.descender + 2
    text(title, x, y + (h - th) / 2, size: 14, weight: .medium, color: fg, align: .center, width: w)
}

func uiField(_ value: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
             focused: Bool = false, muted: Bool = false) {
    let border = focused ? NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
                         : NSColor(calibratedWhite: 0.78, alpha: 1)
    fill(x, y, w, h, .white, radius: 5)
    stroke(x, y, w, h, border, radius: 5)
    text(value, x + 10, y + (h - 18) / 2, size: 14,
         color: muted ? NSColor(calibratedWhite: 0.55, alpha: 1) : NSColor(calibratedWhite: 0.12, alpha: 1))
}

func uiRow(_ title: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
           selected: Bool = false, bold: Bool = false) {
    if selected {
        fill(x, y, w, h, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 0.18), radius: 5)
    }
    let font = NSFont.systemFont(ofSize: 14, weight: bold ? .semibold : .regular)
    let th = font.ascender - font.descender + 2
    text(title, x + 14, y + (h - th) / 2, size: 14, weight: bold ? .semibold : .regular,
         color: NSColor(calibratedWhite: 0.15, alpha: 1))
}

func uiCheck(_ title: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double,
             checked: Bool = false, disabled: Bool = false) {
    fill(x, y, w, h, NSColor(calibratedWhite: 0.98, alpha: 1), radius: 5)
    let boxColor = disabled ? NSColor(calibratedWhite: 0.78, alpha: 1)
                            : (checked ? NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1)
                                       : NSColor(calibratedWhite: 0.65, alpha: 1))
    fill(x + 8, y + (h - 16) / 2, 16, 16, boxColor, radius: 3)
    let font = NSFont.systemFont(ofSize: 14, weight: .regular)
    let th = font.ascender - font.descender + 2
    text(title, x + 32, y + (h - th) / 2, size: 14,
         color: disabled ? NSColor(calibratedWhite: 0.55, alpha: 1) : NSColor(calibratedWhite: 0.15, alpha: 1))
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
    fill(1184, 44, 32, 32, NSColor(calibratedRed: 0.92, green: 0.26, blue: 0.24, alpha: 1), radius: 16)
    let x = NSBezierPath()
    x.move(to: NSPoint(x: 1192, y: Double(H) - 52))
    x.line(to: NSPoint(x: 1208, y: Double(H) - 68))
    x.move(to: NSPoint(x: 1208, y: Double(H) - 52))
    x.line(to: NSPoint(x: 1192, y: Double(H) - 68))
    NSColor.white.setStroke()
    x.lineWidth = 3
    x.stroke()
}, "canvas-close.jpg")

// 5. mail inbox
writeJPEG(image {
    window("邮件 - 收件箱")
    uiButton("撰写", 100, 96, 90, 32, primary: true)
    uiField("搜索邮件", 430, 96, 460, 32, muted: true)
    uiButton("刷新", 1080, 96, 80, 32)
    fill(70, 144, 210, 586, NSColor(calibratedWhite: 0.96, alpha: 1))
    for (i, s) in ["收件箱", "已发送", "草稿", "垃圾邮件"].enumerated() {
        uiRow(s, 80, 156 + Double(i) * 48, 190, 38, selected: i == 0)
    }
    fill(284, 144, 536, 586, NSColor(calibratedWhite: 0.98, alpha: 1))
    for (i, s) in ["财务部：11月发票", "王敏：周会纪要", "系统通知：登录提醒", "采购：报价确认"].enumerated() {
        uiRow(s, 292, 152 + Double(i) * 72, 528, 64, selected: i == 0)
    }
    fill(832, 144, 378, 586, NSColor(calibratedWhite: 0.975, alpha: 1))
    text("11月发票", 850, 182, size: 18, weight: .semibold)
    text("请确认本周报价", 850, 250, size: 15, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    uiButton("回复", 860, 660, 90, 34, primary: true)
    uiButton("转发", 965, 660, 90, 34)
    uiButton("删除", 1070, 660, 90, 34)
}, "mail-inbox.jpg")

// 6. finder files
writeJPEG(image {
    window("下载 - 访达")
    uiButton("返回", 72, 96, 76, 32)
    uiButton("新建文件夹", 880, 96, 130, 32)
    uiField("排序方式：名称", 1014, 96, 170, 32)
    fill(70, 144, 190, 586, NSColor(calibratedWhite: 0.96, alpha: 1))
    for (i, s) in ["桌面", "文稿", "下载", "应用程序"].enumerated() {
        uiRow(s, 76, 142 + Double(i) * 44, 174, 36, selected: i == 2)
    }
    fill(272, 144, 918, 586, NSColor(calibratedWhite: 0.99, alpha: 1))
    stroke(272, 144, 918, 586, NSColor(calibratedWhite: 0.86, alpha: 1))
    text("名称", 292, 152, size: 12, color: NSColor(calibratedWhite: 0.45, alpha: 1))
    for (i, s) in ["draft.txt", "q4-report.txt", "budget.xlsx", "logo.png",
                   "notes.md", "archive.zip", "summary.pdf", "contacts.csv"].enumerated() {
        uiRow(s, 280, 176 + Double(i) * 52, 900, 44, selected: i == 0)
    }
}, "files-finder.jpg")

// 7. textedit toolbar
writeJPEG(image {
    window("format.rtf — 文稿")
    uiField("字体：Helvetica", 72, 96, 180, 32)
    uiField("字号：12", 262, 96, 80, 32)
    uiButton("B", 352, 96, 36, 32)
    uiButton("I", 396, 96, 36, 32)
    uiButton("U", 440, 96, 36, 32)
    uiButton("颜色", 492, 96, 80, 32)
    uiButton("保存", 1098, 96, 80, 32, primary: true)
    fill(100, 160, 1080, 560, .white)
    stroke(100, 160, 1080, 560, NSColor(calibratedWhite: 0.85, alpha: 1))
    text("Quarterly heading", 130, 200, size: 22, weight: .semibold)
    text("Body paragraph stays normal.", 130, 252, size: 15,
         color: NSColor(calibratedWhite: 0.25, alpha: 1))
}, "textedit-toolbar.jpg")

// 8. confirm delete dialog
writeJPEG(image {
    window("邮件 - 收件箱")
    fill(0, 0, Double(W), Double(H), NSColor(calibratedWhite: 0.0, alpha: 0.3))
    card(390, 250, 500, 300, radius: 12)
    text("删除邮件？", 420, 278, size: 20, weight: .semibold, align: .center, width: 440)
    text("这封邮件将被移到“垃圾邮件”。", 420, 330, size: 14,
         color: NSColor(calibratedWhite: 0.3, alpha: 1), align: .center, width: 440)
    uiCheck("不再询问", 390, 404, 160, 32)
    uiButton("取消", 480, 478, 120, 36)
    uiButton("删除", 680, 478, 120, 36, primary: true)
}, "confirm-delete.jpg")

// 9. system settings
writeJPEG(image {
    window("系统设置")
    fill(70, 144, 250, 586, NSColor(calibratedWhite: 0.96, alpha: 1))
    for (i, s) in ["Wi-Fi", "蓝牙", "外观", "桌面与程序坞", "显示器", "键盘"].enumerated() {
        uiRow(s, 82, 150 + Double(i) * 52, 226, 40, selected: i == 2)
    }
    text("外观", 370, 150, size: 22, weight: .semibold)
    uiCheck("自动隐藏程序坞", 350, 208, 200, 32)
    uiCheck("显示路径栏", 350, 258, 200, 32)
    uiCheck("使用深色模式", 350, 308, 200, 32)
    text("外观模式", 520, 364, size: 14, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    uiField("浅色", 620, 356, 220, 32)
    uiCheck("自动切换", 350, 404, 200, 32, disabled: true)
    text("强调色", 520, 454, size: 14, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    uiField("蓝色", 620, 446, 220, 32)
    uiButton("完成", 1070, 672, 100, 36, primary: true)
}, "settings.jpg")

// 10. browser shop
func shopScreen(added: Bool) {
    window("采购订单 — Safari")
    fill(70, 90, 1140, 44, NSColor(calibratedWhite: 0.96, alpha: 1))
    text("首页", 110, 104, size: 14, color: NSColor(calibratedRed: 0.0, green: 0.40, blue: 0.85, alpha: 1))
    text(added ? "购物车 (1)" : "购物车", 1060, 104, size: 14,
         color: NSColor(calibratedRed: 0.0, green: 0.40, blue: 0.85, alpha: 1))
    uiField("搜索商品", 700, 96, 340, 32, muted: true)
    text("筛选", 200, 164, size: 14, color: NSColor(calibratedWhite: 0.3, alpha: 1))
    uiField("全部", 260, 156, 160, 32)
    let cards = [("机械键盘", "¥399", 80.0), ("人体工学鼠标", "¥199", 400.0), ("4K 显示器", "¥2499", 720.0)]
    for item in cards {
        card(item.2, 220, 280, 320)
        fill(item.2 + 24, 244, 232, 36, NSColor(calibratedWhite: 0.95, alpha: 1), radius: 5)
        text(item.0, item.2 + 34, 252, size: 17, weight: .semibold,
             color: NSColor(calibratedRed: 0.0, green: 0.35, blue: 0.75, alpha: 1))
        text(item.1, item.2 + 34, 300, size: 16, weight: .medium,
             color: NSColor(calibratedWhite: 0.2, alpha: 1))
        if added && item.0 == "人体工学鼠标" {
            uiButton("已加入", item.2 + 40, 470, 200, 36, disabled: true)
        } else {
            uiButton("加入购物车", item.2 + 40, 470, 200, 36, primary: true)
        }
    }
    uiButton("上一页", 940, 660, 100, 32)
    uiButton("下一页", 1070, 660, 110, 32)
}
writeJPEG(image { shopScreen(added: false) }, "browser-shop.jpg")
writeJPEG(image { shopScreen(added: true) }, "browser-shop-added.jpg")

// 11. calculator
writeJPEG(image {
    window("计算器")
    fill(390, 120, 500, 90, NSColor(calibratedWhite: 0.18, alpha: 1), radius: 8)
    text("0", 420, 146, size: 36, weight: .semibold, color: .white, align: .right, width: 440)
    let grid = [
        ["C", "±", "%", "÷"],
        ["7", "8", "9", "×"],
        ["4", "5", "6", "−"],
        ["1", "2", "3", "+"],
    ]
    for (r, row) in grid.enumerated() {
        for (c, key) in row.enumerated() {
            uiButton(key, 390 + Double(c) * 125, 240 + Double(r) * 78, 110, 56,
                     dark: !(key.count == 1 && key.first!.isNumber))
        }
    }
    uiButton("0", 390, 552, 235, 56, dark: true)
    uiButton(".", 640, 552, 110, 56, dark: true)
    uiButton("=", 765, 552, 110, 56, primary: true)
}, "calculator.jpg")

// 12. spreadsheet
writeJPEG(image {
    window("sales.numbers — Numbers")
    uiButton("插入", 72, 96, 80, 32)
    uiButton("图表", 162, 96, 80, 32)
    uiButton("格式", 252, 96, 80, 32)
    text("数字格式", 950, 104, size: 13, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    uiField("常规", 1020, 96, 170, 32)
    let rowsData = [
        ["区域", "一月", "二月", "合计"],
        ["华东", "120", "150", "270"],
        ["华北", "80", "90", "170"],
        ["合计", "200", "240", "440"],
    ]
    let colX = [300.0, 520.0, 740.0, 960.0]
    for (r, row) in rowsData.enumerated() {
        for (c, value) in row.enumerated() {
            let x = colX[c]
            let y = 176 + Double(r) * 42
            fill(x, y, 220, 42, r == 0 ? NSColor(calibratedWhite: 0.93, alpha: 1) : .white)
            stroke(x, y, 220, 42, NSColor(calibratedWhite: 0.8, alpha: 1))
            text(value, x, y + 11, size: 14, weight: r == 0 ? .semibold : .regular,
                 align: .center, width: 220)
        }
    }
}, "spreadsheet.jpg")

// 13. preview toolbar
writeJPEG(image {
    window("source.jpg — 预览")
    uiButton("旋转", 72, 96, 80, 32)
    uiButton("裁剪", 162, 96, 80, 32)
    uiButton("标记", 252, 96, 80, 32)
    uiButton("分享", 342, 96, 80, 32)
    uiButton("缩小", 900, 96, 70, 32)
    uiButton("放大", 980, 96, 70, 32)
    uiButton("检查器", 1090, 96, 90, 32)
    fill(90, 150, 770, 570, NSColor(calibratedWhite: 0.9, alpha: 1))
    fill(230, 250, 490, 370, NSColor(calibratedRed: 0.62, green: 0.78, blue: 0.91, alpha: 1), radius: 12)
    fill(330, 330, 290, 210, NSColor(calibratedRed: 0.95, green: 0.86, blue: 0.62, alpha: 1), radius: 10)
    fill(880, 150, 330, 570, NSColor(calibratedWhite: 0.96, alpha: 1))
    text("缩放", 900, 188, size: 13, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    uiField("100%", 950, 180, 220, 32)
    text("色彩空间", 900, 238, size: 13, color: NSColor(calibratedWhite: 0.35, alpha: 1))
    uiField("sRGB", 950, 230, 220, 32)
    text("尺寸 1280 × 800", 950, 290, size: 14)
    uiCheck("显示缩略图", 900, 354, 180, 32)
}, "preview-toolbar.jpg")

// 14. media player
writeJPEG(image {
    window("播放列表 — 音乐")
    uiButton("随机播放", 600, 96, 100, 32)
    uiField("搜索", 860, 96, 300, 32, muted: true)
    fill(70, 144, 200, 586, NSColor(calibratedWhite: 0.96, alpha: 1))
    for (i, s) in ["最近添加", "艺人", "专辑", "歌曲"].enumerated() {
        uiRow(s, 80, 158 + Double(i) * 48, 180, 36, selected: i == 0)
    }
    fill(280, 144, 920, 470, NSColor(calibratedWhite: 0.98, alpha: 1))
    for (i, s) in ["晴天 - 周杰伦", "稻香 - 周杰伦", "夜曲 - 周杰伦", "七里香 - 周杰伦"].enumerated() {
        uiRow(s, 290, 168 + Double(i) * 52, 900, 44, selected: i == 0)
    }
    fill(70, 640, 1140, 90, NSColor(calibratedWhite: 0.94, alpha: 1))
    uiButton("上一首", 520, 660, 80, 32)
    uiButton("播放", 620, 660, 90, 32, primary: true)
    uiButton("下一首", 730, 660, 80, 32)
    fill(960, 666, 200, 20, NSColor(calibratedWhite: 0.76, alpha: 1), radius: 10)
    fill(960, 666, 120, 20, NSColor(calibratedRed: 0.0, green: 0.48, blue: 1.0, alpha: 1), radius: 10)
}, "media-player.jpg")

// 15. chat window
writeJPEG(image {
    window("消息")
    fill(70, 144, 230, 586, NSColor(calibratedWhite: 0.96, alpha: 1))
    for (i, s) in ["产品群", "设计评审", "王敏"].enumerated() {
        uiRow(s, 80, 152 + Double(i) * 52, 210, 38, selected: i == 2)
    }
    text("王敏", 330, 96, size: 18, weight: .semibold)
    fill(320, 150, 890, 460, NSColor(calibratedWhite: 0.98, alpha: 1))
    fill(350, 196, 300, 44, NSColor(calibratedRed: 0.88, green: 0.93, blue: 1.0, alpha: 1), radius: 8)
    text("下午三点开会吗？", 364, 208, size: 14)
    fill(350, 256, 300, 44, NSColor(calibratedWhite: 0.92, alpha: 1), radius: 8)
    text("方案已更新", 364, 268, size: 14)
    fill(320, 620, 890, 110, NSColor(calibratedWhite: 0.95, alpha: 1))
    uiField("输入消息", 330, 630, 620, 56, focused: true, muted: true)
    uiButton("附件", 980, 640, 80, 36)
    uiButton("发送", 1080, 640, 90, 36, primary: true)
}, "chat-window.jpg")
