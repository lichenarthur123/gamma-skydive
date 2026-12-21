import Foundation

/// Builds `POST /v1/chat/completions` requests for action generation and
/// `done` verification. Per `CLIENT-HANDOFF.md` §5 the server forwards
/// `messages` verbatim, so every rule, element table and history block is
/// assembled here.
public enum PromptBuilder {
    public static let stepRules = """
    你是桌面操作代理。只输出动作，每行一条，使用给定文法。多步骤任务按顺序推进，每步做当前最需要的动作；任务中已经满足的条件不要重复操作，还有要求没完成时不要输出 done。完成信息收集或总结后，如果任务还要求发送、提交或转告他人，必须继续执行后续操作（例如 open "飞书" 打开应用、输入内容并发送），不能只输出 say 或 done。
    优先使用元素编号；没有可用编号时才用截图坐标，元素表里没有的控件或文字可按截图用 click x y 点击其位置。坐标原点在当前截图左上角，单位是像素。
    click #N / click #N right / click #N left 2（或 click x y）点击目标；double #N 双击；right #N 右键。
    scroll #N 600：dy 是像素滚动量，dy>0 向下滚动查看页面下方内容，dy<0 向上滚动；通常用 300–600 向下滚动（找不到所需控件或要点击页面底部按钮时用正数 dy）；可在页面中部元素上滚动，或写 scroll 640 400 600 在截图中心滚动。
    type #N "文本"：单行文本框整体替换；多行文本区替换当前选区。type "文本" 输入到当前焦点。
    append #N "文本"：把文本追加到 #N 现有内容末尾，保留原有内容。append "文本" 追加到当前焦点。
    select #N "选项"：打开 #N 的下拉框或菜单，选中文字相同的选项。
    press cmd+a 发送按键组合；open "应用名" 打开应用或文件夹（如 open "飞书"）；wait 500 等待。
    point #N 只标记位置不点击；say "笔记" 更新会话笔记，不改变界面。
    浏览器中只操作网页内容，不要点击标签页、书签栏、扩展或后退/前进/刷新按钮；搜索用页面内的搜索框。在搜索结果或列表页收集多个条目时，直接在当前页用正数 dy 的 scroll 向下滚动查看后续条目，不要点进单个条目详情页；需要返回上一页时用 press cmd+[。
    需要记录多个条目（如商品列表）时，用 say "..." 记录当前截图中明确可见的标题、价格、评分；不要把筛选列表、品牌名或不同条目的信息拼在一起，也不要编造。每次 say 会覆盖原笔记，新笔记要保留之前已记录的全部条目；记录满任务要求的数量后再进行下一步。按页面从上到下的顺序累积条目：每滚动一次，先把这一次截图中新出现的条目补进笔记（保持已有条目、不重排不替换），不要跳过已看到的条目，也不要用后面滚动出来的条目替换前面的条目；达到任务要求的数量后立即停止滚动进入下一步。笔记和要发送的消息都要简洁：每个条目只写序号、标题（可截短到 20 字以内）、价格与评分，总长度不超过 300 字，不要复制整段商品描述。
    元素编号只在当前截图内有效且只能取 [elements] 中列出的编号，不要复用上一帧的编号，不要编造不存在的编号，也不要把 #N 写成 #0。
    如果上一步结果含 NO EFFECT（界面没有变化），换一种做法；导航可用键盘，cmd+↑ 回上一层，cmd+shift+g 前往文件夹。但点击输入框后提示 NO EFFECT 不代表没有获得焦点：下一步直接 type "内容" 输入即可，不要反复点击输入框。
    输入框在元素表里是 textfield / textarea / searchfield（如 #100 textarea ...）；给输入框填内容用 click #N 后 type "内容"，发消息用 press enter；元素表中带 (focused) 的控件当前已有输入焦点，直接 type "内容" 即可，不必再次点击。目标会话尚未打开时，先在消息列表或搜索结果中点击该联系人的会话条目（列表项）打开聊天；聊天窗口已经打开时直接往底部输入框输入，不要点击窗口顶部的聊天标题、联系人名或头像，那会打开资料卡而不是输入消息。
    只有任务的全部要求都真正完成后才能输出 done "总结"；只要还有任何一步没完成，必须输出下一步动作，不能输出 done。done 中不得写“接下来需要…”。确实无法继续时输出 fail "原因"。
    不要输出解释、Markdown、空行或编号。
    可用动作：%@
    """

    public static let verifyTemplate = """
    你在检查桌面操作是否完成任务。请结合执行的动作记录和两张截图逐项核对任务要求。
    任务：%@
    执行的动作：
    %@

    第一张图是操作前，第二张图是操作后（最后一步的效果）。动作记录包含之前各步骤的执行结果，可作为已完成步骤的证据。
    逐项检查：只有任务的每个要求都已完成，并且能在截图或动作记录中看到证据时，才输出 ok。
    如果还有要求没完成（例如设置未生效、还没搜索、商品总结不完整或明显编造、消息还没发送），或动作记录里出现“接下来需要”“还未完成”等未完成迹象，必须输出 reject 并说明未完成项。
    只输出一行：ok "原因" 或 reject "原因"；无法判断时输出 unknown "原因"。
    """

    public static func stepSystem(caps: [String]) -> String {
        String(format: stepRules, caps.joined(separator: ", "))
    }

    public static func stepUserText(task: String, elements: [String], history: [HistoryItem],
                                    notes: String, prompt: Config.Prompt) -> String
    {
        let total = elements.count
        let limit = max(1, prompt.maxElements)
        let shown = Array(elements.prefix(limit))
        var elementBlock = shown.isEmpty ? "(无)" : shown.joined(separator: "\n")
        if total > shown.count {
            elementBlock += "\n（共 \(total) 个元素，仅列出前 \(shown.count) 个）"
        }

        let historyLimit = max(1, prompt.historyLimit)
        let recentHistory = Array(history.suffix(historyLimit))
        let historyBlock = recentHistory.isEmpty
            ? "(无)"
            : recentHistory.map { item in
                item.a.isEmpty ? item.r : "\(item.a) -> \(item.r)"
            }.joined(separator: "\n")

        let trimmedNotes = String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(800))
        let notesBlock = trimmedNotes.isEmpty ? "(无)" : trimmedNotes

        return """
        任务：\(task)

        [elements]
        \(elementBlock)

        [history]
        \(historyBlock)

        [notes]
        \(notesBlock)
        """
    }

    public static func stepRequest(task: String, caps: [String], elements: [String],
                                   history: [HistoryItem], notes: String, image: Data,
                                   prompt: Config.Prompt, temperature: Double? = nil) -> ChatRequest
    {
        let userText = stepUserText(task: task, elements: elements, history: history,
                                    notes: notes, prompt: prompt)
        return ChatRequest(
            messages: [
                .system(stepSystem(caps: caps)),
                .user(text: userText, images: [image]),
            ],
            temperature: temperature ?? prompt.temperature,
            topP: prompt.topP,
            maxTokens: prompt.maxTokens,
            stream: true,
            chatTemplateKwargs: ChatTemplateKwargs(enableThinking: false),
            guidedGrammar: ActionsGrammar.ebnf,
            streamOptions: StreamOptions(includeUsage: true)
        )
    }

    public static func verifyText(task: String, actions: [String]) -> String {
        let list = actions.isEmpty ? "(无)" : actions.joined(separator: "\n")
        return String(format: verifyTemplate, task, list)
    }

    public static func verifyRequest(task: String, actions: [String], before: Data, after: Data,
                                     maxTokens: Int) -> ChatRequest
    {
        ChatRequest(
            messages: [
                .user(text: verifyText(task: task, actions: actions), images: [before, after]),
            ],
            temperature: 0,
            maxTokens: maxTokens,
            chatTemplateKwargs: ChatTemplateKwargs(enableThinking: false),
            guidedGrammar: ActionsGrammar.verifyEBNF
        )
    }
}
