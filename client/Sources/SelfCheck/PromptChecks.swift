import Foundation
import GammaSkydiveCore

func promptChecks() {
    let caps = Verb.allCases.map(\.rawValue).sorted()
    let system = PromptBuilder.stepSystem(caps: caps)
    check.expect(system.contains("NO EFFECT"), "system mentions NO EFFECT")
    check.expect(system.contains("dy>0") && system.contains("dy<0"), "system explains scroll direction")
    check.expect(system.contains("select #N"), "system explains select")
    check.expect(system.contains("append #N"), "system explains append")
    check.expect(system.contains("type #N"), "system explains type")
    check.expect(system.contains("done \""), "system explains done")
    check.expect(system.contains("fail \""), "system explains fail")
    check.expect(system.contains("坐标原点在当前截图左上角"), "system explains coordinates")
    check.expect(system.contains("可用动作：\(caps.joined(separator: ", "))"), "system lists caps")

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
