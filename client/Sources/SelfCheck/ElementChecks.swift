import Foundation
import GammaSkydiveCore

func elementChecks() {
    func element(_ n: Int, role: String = "button", label: String = "保存", value: String = "",
                 box: [Double] = [800, 60, 136, 36], enabled: Bool = true, secure: Bool = false) -> Element
    {
        Element(n: n, pid: 42, role: role, label: label, value: value, box: box,
                center: [box[0] + box[2] / 2, box[1] + box[3] / 2], enabled: enabled,
                secure: secure, window: "Untitled")
    }

    check.expectEqual(element(1).wireLine, "#1 button \"保存\" @868,78", "wire line")
    check.expectEqual(
        element(2, role: "textfield", label: "搜索", value: "周报", box: [200, 120, 44, 32], enabled: false).wireLine,
        "#2 textfield \"搜索\" = \"周报\" (disabled) @222,136", "wire line value")
    check.expectEqual(element(3, label: "say \"hi\"").wireLine, "#3 button \"say \\\"hi\\\"\" @868,78", "wire escapes")
    check.expectEqual(element(4, label: "", value: "", box: [0, 0, 10, 10]).wireLine, "#4 button @5,5", "wire empty")
    check.expectEqual(
        Element(n: 5, pid: 42, role: "textarea", label: "输入消息", value: "", box: [10, 20, 200, 40],
                center: [110, 40], enabled: true, secure: false, window: "飞书", focused: true).wireLine,
        "#5 textarea \"输入消息\" (focused) @110,40", "wire focused")
    check.expectEqual(ElementRole.displayValue("请输入消息 \u{200B} \u{200B} 真实内容", placeholder: "请输入消息"),
                      "真实内容", "display value strips placeholder")
    check.expectEqual(ElementRole.displayValue("请输入消息 \u{200B}", placeholder: "请输入消息"), "",
                      "display value placeholder only")
    check.expectEqual(ElementRole.displayValue("真实内容", placeholder: ""), "真实内容",
                      "display value no placeholder")

    check.expectEqual(ElementRole.normalize("AXButton"), "button", "role button")
    check.expectEqual(ElementRole.normalize("AXSearchField"), "searchfield", "role search")
    check.expectEqual(ElementRole.normalize("AXSomethingNew"), "somethingnew", "role fallback")
    check.expectEqual(ElementRole.normalize(""), "unknown", "role empty")

    let table = ElementTable(frameID: "f_0189", builtAt: 1, elements: [element(1), element(2)])
    check.expectEqual(table.id, "t_f_0189", "table id")
    check.expectEqual(table.resolve(2)?.n, 2, "resolve")
    check.expectNil(table.resolve(9), "resolve missing")
    check.expectEqual(table.wireLines.count, 2, "wire lines")

    let secured = ElementTable(frameID: "f_1", builtAt: 0,
                               elements: [element(1), element(2, role: "textfield", secure: true)])
    check.expectEqual(secured.secureNumbers, [2], "secure numbers")

    let e = element(1)
    check.expectNil(ElementCheck.changed(expected: e.snapshot, now: e.snapshot), "same snapshot")

    var moved = e
    moved.box = [800.5, 60, 136, 36]
    check.expectNil(ElementCheck.changed(expected: e.snapshot, now: moved.snapshot), "sub-pixel move")
    moved.box = [810, 60, 136, 36]
    check.expectEqual(ElementCheck.changed(expected: e.snapshot, now: moved.snapshot), "box moved", "box moved")

    var relabeled = e
    relabeled.label = "取消"
    check.expectEqual(ElementCheck.changed(expected: e.snapshot, now: relabeled.snapshot), "label changed", "label")

    var unlabeled = e
    unlabeled.label = ""
    check.expectNil(ElementCheck.changed(expected: unlabeled.snapshot, now: e.snapshot), "empty label is unknown")
    check.expectNil(ElementCheck.changed(expected: e.snapshot, now: unlabeled.snapshot), "empty now is unknown")

    check.expectEqual(ElementCheck.changed(expected: e.snapshot, now: nil), "element gone", "gone")

    // Finder exposes one sidebar entry as row + cell + static text.
    let row = element(1, role: "row", label: "下载", box: [100, 260, 180, 24])
    let cell = element(2, role: "cell", label: "下载", box: [100, 260, 180, 24])
    let echo = element(3, role: "text", label: "", value: "下载", box: [112, 264, 60, 16])
    check.expectEqual(ElementCompaction.keep([row, cell, echo]), [1], "sidebar echo collapses to cell")
    check.expectEqual(ElementCompaction.keep([row, echo, cell]), [2], "later cell replaces row")

    let elsewhere = element(4, role: "cell", label: "下载", box: [600, 260, 180, 24])
    check.expectEqual(ElementCompaction.keep([cell, elsewhere]).count, 2, "same label, other box kept")

    let button = element(5, role: "button", label: "保存", box: [800, 60, 136, 36])
    let buttonText = element(6, role: "text", label: "", value: "保存", box: [820, 70, 60, 16])
    check.expectEqual(ElementCompaction.keep([button, buttonText]), [0], "button beats its text")

    let unnamed = element(7, label: "", value: "", box: [800, 60, 136, 36])
    check.expectEqual(ElementCompaction.keep([unnamed, unnamed]).count, 2, "unlabeled kept")
}
