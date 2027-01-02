import CoreGraphics
import Foundation
import GammaSkydiveCore
import ImageIO

func promptChecks() {
    let caps = Verb.allCases.map(\.rawValue).sorted()
    let system = PromptBuilder.stepSystem(caps: caps)
    check.expect(system.contains("NO EFFECT"), "system mentions NO EFFECT")
    check.expect(system.contains("dy>0") && system.contains("dy<0"), "system explains scroll direction")
    check.expect(system.contains("select #N"), "system explains select")
    check.expect(system.contains("append #N"), "system explains append")
    check.expect(system.contains("type #N"), "system explains type")
    check.expect(system.contains("move #N"), "system explains move")
    check.expect(system.contains("drag x1 y1 x2 y2"), "system explains drag")
    check.expect(system.contains("drag 可带中间点"), "system explains drag waypoints")
    check.expect(!system.contains("drag 450 600 520 470 640 430 760 470 850 600"),
                 "system drops fixed numeric drag example")
    check.expect(system.contains("可用于连续曲线拖拽"), "system explains curved drag generically")
    check.expect(system.contains("评分") && system.contains("可选") && system.contains("加分"),
                 "system encourages optional scoring and bonus goals")
    check.expect(system.contains("不影响必选目标完成的前提下"),
                 "system bounds optional goal attempts by required goals")
    check.expect(system.contains("一次 type 只输入一条单行命令"),
                 "system explains terminal single-line command")
    check.expect(system.contains("不要用多行 heredoc 或带换行的脚本"),
                 "system forbids multiline terminal scripts")
    check.expect(system.contains("先读终端当前输出再换一种方法"),
                 "system explains terminal failure recovery")
    check.expect(system.contains("不要原样重复同一条命令"),
                 "system forbids repeating failing terminal command")
    check.expect(system.contains("先用 ls 或 mdfind -name 确认真实路径"),
                 "system requires confirming real file paths")
    check.expect(system.contains("不要使用臆测路径"),
                 "system forbids guessed file paths")
    check.expect(system.contains("say 只是会话笔记，不代表任何界面或文件结果"),
                 "system clarifies say is notes only")
    check.expect(system.contains("未实际产出并验证文件前不得输出 done"),
                 "system blocks done before file output")
    check.expect(system.contains("不得用 say 代替写文件"),
                 "system forbids say as file-writing substitute")
    check.expect(system.contains("打开字体或选项面板后如果列表很长"),
                 "system explains long font or option panel lists")
    check.expect(system.contains("用键盘输入或搜索定位目标项"),
                 "system explains locating panel items via keyboard or search")
    check.expect(system.contains("不要反复滚动或盲点坐标"),
                 "system forbids blind scrolling and clicking in panels")
    check.expect(system.contains("连续两步结果没有变化或连续失败时"),
                 "system explains repeated failure self-correction")
    check.expect(system.contains("改键盘、改菜单、改终端"),
                 "system suggests switching input methods on repeated failure")
    check.expect(system.contains("不要原样重发同一个动作"),
                 "system forbids resending identical action")
    check.expect(system.contains("不要输出空响应"),
                 "system forbids empty responses")
    for word in ["雪地", "落水", "企鹅", "墨水", "画布", "拱形桥", "缺口", "鱼", "小鱼"] {
        check.expect(!system.contains(word), "system avoids case-specific word: \(word)")
        check.expect(!PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains(word),
                     "verify text avoids case-specific word: \(word)")
    }
    check.expect(system.contains("截图到动作执行之间存在延迟"), "system explains screenshot-to-action latency")
    check.expect(system.contains("不要把旧截图的像素位置直接照搬"),
                 "system forbids reusing stale screenshot coordinates")
    check.expect(system.contains("当附图带坐标网格时，按网格刻度读取/换算目标坐标"),
                 "system explains coordinate grid reading")
    check.expect(system.contains("focus #N"), "system explains focus")
    check.expect(system.contains("point #N"), "system explains point")
    check.expect(system.contains("done \""), "system explains done")
    check.expect(system.contains("不要为了确认再点保存、提交或加入类按钮"), "system explains completed done guard")
    check.expect(system.contains("fail \""), "system explains fail")
    check.expect(system.contains("明确要求输出 fail"), "system explains explicit fail requests")
    check.expect(system.contains("坐标原点在当前截图左上角"), "system explains coordinates")
    check.expect(system.contains("可用动作：\(caps.joined(separator: ", "))"), "system lists caps")
    check.expect(system.contains("alt+cmd+c"), "system explains preview adjust color shortcut")
    check.expect(system.contains("press cmd+l 聚焦地址栏"), "system explains Chrome address bar shortcut")
    check.expect(system.contains("chrome://password-manager/passwords"), "system explains Chrome password settings URL")
    check.expect(system.contains("标题为「Save」的原生保存窗口"), "system explains Chrome PDF save window")
    check.expect(system.contains("不会对正文直接 type 字体名") || system.contains("不要对正文直接 type 字体名"), "system protects TextEdit body when changing font")
    check.expect(system.contains("textutil -convert txt"), "system explains TextEdit font fallback")
    check.expect(system.contains("导出为PDF"), "system explains TextEdit PDF export menu")
    check.expect(system.contains("不要反复点击正文把光标移走"), "system explains TextEdit alignment without caret shuffling")
    check.expect(system.contains("查找栏保持打开也可以保存"), "system explains TextEdit save without closing find bar")
    check.expect(system.contains("mdfind -name"), "system explains terminal file search")
    check.expect(system.contains("pbcopy"), "system explains clipboard copy")
    check.expect(system.contains("xargs -0 -I{} cp {}"), "system explains safe recursive copy command")
    check.expect(system.contains("for f in 前缀-*"), "system explains finder batch rename")
    check.expect(system.contains("表格（如 Numbers）的单元格"), "system explains table cell typing")
    check.expect(system.contains("让选中项自动下移"), "system explains table column fill")
    check.expect(system.contains("单元格显示「正在编辑」"), "system explains table cell editing state")
    check.expect(system.contains("不要连续多步只输出 say"), "system forbids say-only steps")
    check.expect(system.contains("press ctrl+u"), "system explains terminal line clear")
    check.expect(system.contains("输入行为空时不要按 ctrl+u"), "system guards empty terminal line clear")
    check.expect(system.contains("press ctrl+c 中断"), "system explains terminal continuation recovery")
    check.expect(system.contains("command not found"), "system explains terminal stale input")
    check.expect(system.contains("PDFKit"), "system explains PDF text extraction")
    check.expect(system.contains("不要用 say 复述论文信息或计划"), "system keeps author extraction moving to export")
    check.expect(system.contains("export d to POSIX file"), "system explains Numbers xlsx export")
    check.expect(system.contains("覆盖目标文件"), "system explains export overwrite")
    check.expect(system.contains("插入」>「工作表"), "system explains new Numbers sheet")
    check.expect(system.contains("复制工作表"), "system warns against sheet duplication")
    check.expect(system.contains("=(SUM(HOUR(B3:B7))+SUM(MINUTE(B3:B7))/60)*F3"), "system explains time conversion formula")
    check.expect(system.contains("公式错误"), "system explains formula error recovery")
    check.expect(system.contains("若单元格已显示数值或「公式结果」"), "system explains formula result confirmation")
    check.expect(system.contains("HOUR(起始:结束)"), "system explains Numbers time formula")
    check.expect(system.contains("不要修改任务没要求改的原有汇总单元格"), "system warns against touching unrelated formula cells")
    check.expect(system.contains("最顶部菜单栏的「插入」>「工作表」"), "system locates menu bar insert")
    check.expect(system.contains("工具栏里的「插入」按钮"), "system distinguishes toolbar insert")
    check.expect(system.contains("标题行") && system.contains("标题列"), "system explains Numbers header rows")
    check.expect(system.contains("直接在终端用 osascript 完成建表"), "system keeps xlsx work in terminal osascript")
    check.expect(system.contains("AppleScript 的 cell \"A1\"/\"B1\"/\"C1\" 写表头"), "system explains Numbers AppleScript row offset")
    check.expect(system.contains("导出命令没有输出，回到命令提示符即表示成功"), "system explains silent export completion")
    check.expect(system.contains("不要再点击它们或反复按 enter"), "system stops repeated cell clicks")
    check.expect(system.contains("cmd+s"), "system explains TextEdit save")
    check.expect(system.contains("下方是「替换为」框"), "system explains TextEdit find and replace fields")
    check.expect(system.contains("Numbers Creator Studio"), "system explains Numbers app name")
    check.expect(system.contains("export front document"), "system explains Numbers AppleScript export")
    check.expect(system.contains("get name of every document"), "system explains Numbers document check")
    check.expect(system.contains("set value of cell"), "system explains Numbers AppleScript cell write")
    check.expect(system.contains("只填好单元格或只按过 cmd+s 还没导出时不能输出 done"), "system blocks done before export")
    check.expect(PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains("只改完界面没有保存时输出 reject"),
                 "verify requires save evidence")
    check.expect(PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains("Numbers 里的 cmd+s 不算保存到 .xlsx"),
                 "verify rejects Numbers cmd+s only")
    check.expect(PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains("不要猜测或脑补屏幕上不存在的文件或条目"),
                 "verify forbids invented missing items")
    check.expect(PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains("未过关、失败、结算未达标、超时"),
                 "verify rejects failed or unpassed settlement")
    check.expect(PromptBuilder.verifyText(task: "t", actions: ["click #1"]).contains("即使动作记录看起来完整也必须输出 reject"),
                 "verify does not trust a complete action log alone")
    let verifyText = PromptBuilder.verifyText(task: "t", actions: ["click #1"])
    check.expect(verifyText.contains("即使任务文本只要求看到结算或结果画面就停下"),
                 "verify rejects unmet results even when task only asks to stop at results screen")
    check.expect(verifyText.contains("任务要求达成的结果指标（如正确率）明显未达任务要求"),
                 "verify rejects clearly unmet result metrics")
    check.expect(verifyText.contains("仅展示得分 a/b（b 为满分或加分上限、任务未要求达到该分值）不能单独判为未完成"),
                 "verify does not fail a done for a score below the maximum")
    check.expect(verifyText.contains("输出 ok 必须引用截图或动作记录中的明确完成证据"),
                 "verify ok requires explicit evidence")
    check.expect(verifyText.contains("证据不足时输出 unknown"),
                 "verify uses unknown when evidence is insufficient")

    var prompt = Config.Prompt()
    prompt.maxElements = 3
    prompt.historyLimit = 2
    let elements = (1...5).map { "#\($0) button \"B\($0)\" @10,10" }
    let history = [
        HistoryItem(a: "click #1", r: "ok"),
        HistoryItem(a: "click #2", r: "ok"),
        HistoryItem(a: "click #3", r: "ok"),
        HistoryItem(a: "", r: "FAILED: stream_error"),
    ]
    let text = PromptBuilder.stepUserText(task: "打开设置", elements: elements, history: history,
                                          notes: "", prompt: prompt)
    check.expect(text.contains("任务：打开设置"), "user text task")
    check.expect(text.contains("#1 button \"B1\""), "user text keeps first elements")
    check.expect(text.contains("#3 button \"B3\""), "user text keeps element limit")
    check.expect(!text.contains("#4 button"), "user text truncates elements")
    check.expect(text.contains("共 5 个元素，仅列出前 3 个"), "user text element truncation marker")
    check.expect(!text.contains("click #1 -> ok"), "user text truncates old history")
    check.expect(text.contains("click #3 -> ok"), "user text keeps recent history")
    check.expect(text.contains("FAILED: stream_error"), "user text formats empty action history")
    check.expect(text.contains("[notes]\n(无)"), "user text empty notes marker")
    let longNotes = String(repeating: "a", count: 850)
    let longText = PromptBuilder.stepUserText(task: "t", elements: [], history: [], notes: longNotes,
                                              prompt: prompt)
    check.expect(longText.contains(String(repeating: "a", count: 800)) &&
                 !longText.contains(String(repeating: "a", count: 801)), "user text notes cap")
    check.expect(longText.contains("[elements]\n(无)"), "user text empty elements marker")

    let image = Data([0xFF, 0xD8, 0x00])
    let request = PromptBuilder.stepRequest(task: "test", caps: caps, elements: elements,
                                            history: history, notes: "note", image: image,
                                            prompt: Config.Prompt())
    check.expectEqual(request.messages.count, 2, "step request messages")
    check.expectEqual(request.messages[0].role, "system", "step request system role")
    check.expectEqual(request.messages[1].role, "user", "step request user role")
    check.expectEqual(request.temperature, 0.1, "step request temperature")
    check.expectEqual(request.topP, 0.9, "step request top_p")
    check.expectEqual(request.maxTokens, 512, "step request max_tokens")
    check.expectEqual(request.stream, true, "step request stream")
    check.expectEqual(request.chatTemplateKwargs, ChatTemplateKwargs(enableThinking: false),
                      "step request chat_template_kwargs")
    check.expectEqual(request.streamOptions, StreamOptions(includeUsage: true),
                      "step request stream_options")
    check.expectEqual(request.guidedGrammar, ActionsGrammar.ebnf, "step request grammar")
    if case .parts(let parts) = request.messages[1].content {
        check.expectEqual(parts.count, 2, "step request user content parts")
        check.expectEqual(parts[0].type, "text", "step request text first")
        check.expectEqual(parts[1].type, "image_url", "step request image last")
        check.expectEqual(parts[1].imageURL?.url,
                          "data:image/jpeg;base64,\(image.base64EncodedString())",
                          "step request image data url")
    } else {
        check.expect(false, "step request user content not parts")
    }

    let retry = PromptBuilder.stepRequest(task: "test", caps: caps, elements: elements,
                                          history: history, notes: "note", image: image,
                                          prompt: Config.Prompt(), temperature: 0)
    check.expectEqual(retry.temperature, 0, "step request temperature override")

    check.expectEqual(ScreenshotGrid.interval, 100, "screenshot grid default interval")
    var thinkingPrompt = Config.Prompt()
    thinkingPrompt.thinking = true
    let thinkingRequest = PromptBuilder.stepRequest(task: "test", caps: caps, elements: elements,
                                                    history: history, notes: "note", image: image,
                                                    prompt: thinkingPrompt)
    check.expectEqual(thinkingRequest.chatTemplateKwargs?.enableThinking, true,
                      "step request thinking follows prompt config")
    check.expectEqual(request.chatTemplateKwargs?.enableThinking, false,
                      "step request thinking default off")

    if let sample = makeTestJPEG(width: 250, height: 180) {
        let offRequest = PromptBuilder.stepRequest(task: "test", caps: caps, elements: elements,
                                                   history: history, notes: "note", image: sample,
                                                   prompt: Config.Prompt())
        if case .parts(let parts) = offRequest.messages[1].content {
            check.expectEqual(parts[1].imageURL?.url,
                              "data:image/jpeg;base64,\(sample.base64EncodedString())",
                              "coordinate grid off keeps image bytes unchanged")
        } else {
            check.expect(false, "coordinate grid off content not parts")
        }

        var gridPrompt = Config.Prompt()
        gridPrompt.coordinateGrid = true
        let onRequest = PromptBuilder.stepRequest(task: "test", caps: caps, elements: elements,
                                                  history: history, notes: "note", image: sample,
                                                  prompt: gridPrompt)
        if case .parts(let parts) = onRequest.messages[1].content,
           let url = parts[1].imageURL?.url,
           let comma = url.firstIndex(of: ","),
           let encoded = Data(base64Encoded: String(url[url.index(after: comma)...]))
        {
            check.expect(url.hasPrefix("data:image/jpeg;base64,"),
                         "coordinate grid keeps jpeg data url")
            check.expect(encoded != sample, "coordinate grid overlays image")
            if let size = jpegSize(encoded) {
                check.expectEqual(size.width, 250, "coordinate grid keeps image width")
                check.expectEqual(size.height, 180, "coordinate grid keeps image height")
            } else {
                check.expect(false, "coordinate grid output decodable jpeg")
            }
        } else {
            check.expect(false, "coordinate grid request image not decodable")
        }
        check.expectNil(ScreenshotGrid.overlay(jpeg: Data([0xFF, 0xD8, 0x00])),
                        "coordinate grid rejects invalid jpeg")
        if let fine = ScreenshotGrid.overlay(jpeg: sample, gridInterval: 50),
           let size = jpegSize(fine)
        {
            check.expectEqual(size.width, 250, "coordinate grid 50 keeps image width")
            check.expectEqual(size.height, 180, "coordinate grid 50 keeps image height")
            check.expect(fine != sample, "coordinate grid 50 overlays image")
        } else {
            check.expect(false, "coordinate grid 50 output decodable jpeg")
        }
    } else {
        check.expect(false, "test jpeg generation failed")
    }

    if let data = try? JSONEncoder().encode(request),
       let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    {
        let allowed: Set<String> = ["messages", "temperature", "top_p", "max_tokens", "stream",
                                    "chat_template_kwargs", "guided_grammar", "stream_options"]
        check.expect(Set(object.keys).isSubset(of: allowed), "request only uses whitelisted fields")
        check.expect(object["guided_grammar"] != nil, "request has guided_grammar")
        check.expect(object["chat_template_kwargs"] != nil, "request has chat_template_kwargs")
        check.expect(object["stream_options"] != nil, "request has stream_options")
    } else {
        check.expect(false, "request not JSON encodable")
    }

    let otherElements = elements + ["#9 button \"Other\" @20,20"]
    let request2 = PromptBuilder.stepRequest(task: "test", caps: caps, elements: otherElements,
                                             history: history, notes: "note", image: image,
                                             prompt: Config.Prompt())
    check.expectEqual(request.messages[0], request2.messages[0], "system prefix is stable across steps")
    if case .parts(let p1) = request.messages[1].content,
       case .parts(let p2) = request2.messages[1].content
    {
        let t1 = p1.first?.text ?? ""
        let t2 = p2.first?.text ?? ""
        check.expect(t1.hasPrefix("任务：test\n\n"), "user text starts with task")
        check.expect(t1.contains("click #1") && t2.contains("#9 button"),
                     "user text carries elements")
    }

    let before = Data([0xFF, 0xD8, 0x01])
    let after = Data([0xFF, 0xD8, 0x02])
    let verify = PromptBuilder.verifyRequest(task: "检查", actions: ["click #1 left 1"],
                                             before: before, after: after, maxTokens: 64)
    check.expectEqual(verify.messages.count, 1, "verify request single message")
    check.expectEqual(verify.messages.first?.role, "user", "verify request role")
    check.expectEqual(verify.temperature, 0, "verify request temperature")
    check.expectNil(verify.topP, "verify request no top_p")
    check.expectEqual(verify.maxTokens, 64, "verify request max_tokens")
    check.expectNil(verify.stream, "verify request non-streaming")
    check.expectNil(verify.streamOptions, "verify request no stream_options")
    check.expectEqual(verify.chatTemplateKwargs, ChatTemplateKwargs(enableThinking: false),
                      "verify request thinking disabled")
    check.expectEqual(verify.guidedGrammar, ActionsGrammar.verifyEBNF, "verify request grammar")
    if case .parts(let parts) = verify.messages.first?.content {
        check.expectEqual(parts.count, 3, "verify request parts")
        check.expect(parts[0].text?.contains("任务：检查") == true, "verify text task")
        check.expect(parts[0].text?.contains("click #1 left 1") == true, "verify text actions")
        check.expectEqual(parts[1].imageURL?.url,
                          "data:image/jpeg;base64,\(before.base64EncodedString())",
                          "verify before image")
        check.expectEqual(parts[2].imageURL?.url,
                          "data:image/jpeg;base64,\(after.base64EncodedString())",
                          "verify after image")
    } else {
        check.expect(false, "verify request content not parts")
    }
}

func grammarChecks() {
    let ebnf = ActionsGrammar.ebnf
    for verb in Verb.allCases {
        let needle: String
        switch verb {
        case .right: needle = "\"right \""
        default: needle = "\"\(verb.rawValue) "
        }
        check.expect(ebnf.contains(needle), "grammar covers verb \(verb.rawValue)")
    }
    check.expect(ebnf.contains("select ::= \"select #\""), "grammar has select")
    check.expect(ebnf.contains("append ::= \"append \""), "grammar has append text form")
    check.expect(ebnf.contains("append #"), "grammar has append element form")
    check.expect(ebnf.contains("double ::= \"double \" target\n"), "grammar double has target only")
    check.expect(ebnf.contains("scroll ::= \"scroll \" target \" dy \""), "grammar has scroll dy form")
    check.expect(ebnf.contains("button_opt") && ebnf.contains("count_opt"), "grammar has click options")
    for key in ["cmd", "command", "ctrl", "control", "alt", "option", "shift",
                "return", "enter", "tab", "escape", "esc", "space", "delete", "backspace",
                "up", "down", "left", "right", "home", "end", "pageup", "pagedown",
                "f1", "f12"] {
        check.expect(ebnf.contains("\"\(key)\""), "grammar has key \(key)")
    }
    check.expect(ebnf.contains("char ::= [^\"\\\\\\n] | \"\\\\\" [\"\\\\\" \"n\" \"t\"]"),
                 "grammar string escapes")
    check.expect(!ebnf.contains("\"fn\""), "grammar omits unsupported key fn")

    let verify = ActionsGrammar.verifyEBNF
    check.expect(verify.contains("verdict ::= \"ok\" | \"reject\" | \"unknown\""),
                 "verify grammar verdicts")
    check.expect(verify.contains("root ::= verdict \" \" string"), "verify grammar root")
}

func completionChecks() {
    var buffer = CompletionLineBuffer()
    check.expect(buffer.feed("click ").isEmpty, "partial line buffered")
    check.expectEqual(buffer.feed("#1\nclick #2\r\n\n"), ["click #1", "click #2"],
                      "cross-chunk lines and crlf")
    check.expect(buffer.finish(finishReason: "stop").isEmpty, "no tail after newline")
    check.expectEqual(buffer.finish(finishReason: nil), [], "empty finish")

    var tailStop = CompletionLineBuffer()
    check.expect(tailStop.feed("done \"ok\"").isEmpty, "tail without newline buffered")
    check.expectEqual(tailStop.finish(finishReason: "stop"), ["done \"ok\""],
                      "stop flushes tail line")
    check.expect(tailStop.finish(finishReason: "stop").isEmpty, "tail flushed once")

    var tailLength = CompletionLineBuffer()
    check.expect(tailLength.feed("click #1\ndone \"o").map { $0 } == ["click #1"],
                 "complete line before truncated tail")
    check.expect(tailLength.finish(finishReason: "length").isEmpty,
                 "length discards truncated tail")

    var tailNil = CompletionLineBuffer()
    _ = tailNil.feed("click #1")
    check.expect(tailNil.finish(finishReason: nil).isEmpty, "unknown finish discards tail")

    var spaces = CompletionLineBuffer()
    check.expect(spaces.feed("   \n\t\nclick #1\n").count == 1, "blank lines skipped")
}

func verifyChecks() {
    check.expectEqual(VerifyParser.parse("ok \"完成\""), .ok(reason: "完成"), "verify ok")
    check.expectEqual(VerifyParser.parse("reject \"not saved\""), .reject(reason: "not saved"),
                      "verify reject")
    check.expectEqual(VerifyParser.parse("unknown \"not sure\""), .unknown(reason: "not sure"),
                      "verify unknown")
    check.expectEqual(VerifyParser.parse("\n\n  OK \"YES\"  \n"), .ok(reason: "YES"),
                      "verify case and first line")
    check.expectEqual(VerifyParser.parse("ok"), .ok(reason: ""), "verify bare ok")
    check.expectEqual(VerifyParser.parse("ok done"), .ok(reason: "done"), "verify unquoted reason")
    check.expectEqual(VerifyParser.parse(#"reject "a \"b\" c""#), .reject(reason: "a \"b\" c"),
                      "verify quoted escapes")
    check.expectEqual(VerifyParser.parse("ok \"\""), .ok(reason: ""), "verify empty quoted reason")
    check.expectNil(VerifyParser.parse(nil), "verify nil")
    check.expectNil(VerifyParser.parse("   \n "), "verify empty")
    check.expectNil(VerifyParser.parse("garbage response"), "verify garbage")
    check.expectNil(VerifyParser.parse("okay \"x\""), "verify unknown verdict word")
}

private func makeTestJPEG(width: Int, height: Int) -> Data? {
    guard let context = CGContext(data: nil, width: width, height: height,
                                  bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.setFillColor(CGColor(red: 0.85, green: 0.9, blue: 0.95, alpha: 1))
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    guard let image = context.makeImage() else { return nil }
    let output = CFDataCreateMutable(nil, 0)!
    guard let destination = CGImageDestinationCreateWithData(
        output, "public.jpeg" as CFString, 1, nil
    ) else { return nil }
    CGImageDestinationAddImage(destination, image,
                               [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return nil }
    return output as Data
}

private func jpegSize(_ data: Data) -> (width: Int, height: Int)? {
    guard let source = CGImageSourceCreateWithData(data as CFData, nil),
          let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
    else { return nil }
    return (image.width, image.height)
}
