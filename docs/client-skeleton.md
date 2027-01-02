# 客户端骨架（Client Skeleton）

- 状态：骨架 / v0.11
- 最后更新：2027-01-01
- 范围：本机进程的架构、模块边界、内部接口、提示词装配、动作语义、安全规则、日志与恢复
- 权威性：本文档是**客户端架构与本地契约**的权威来源。跨端 HTTP/SSE 契约见 `docs/server-skeleton.md` §4；两者冲突时以服务端文档的 API 定义为准，并在同一提交内修正本文档引用。

## 1. 定位

客户端是本机上的**执行者与唯一真相源**：负责观察、脱敏、提示词装配、动作解析与校验、执行、安全与记录；不做模型推理。服务端已降级为原始模型网关，客户端是提示词、动作 DSL 文法、解析、`done` 校验与会话笔记的唯一真相源。

### 1.1 职责

- 常驻采集屏幕，维护"最新帧"槽位与短环形缓冲
- 提取可交互元素并编号，生成叠加层
- 上传前做本地脱敏
- 装配 chat `messages` 与 `guided_grammar`（动作生成与 `done` 校验）
- 解析 SSE `delta.content`，按行解析、校验并执行动作
- 维护会话笔记（模型 `say` 与客户端提示）与历史
- 对 `done` 做前后帧校验（客户端发非流式 chat 请求并解析 `ok` / `reject` / `unknown`）
- 处理空回复重试与 429/503/504 退避重试
- 过安全门，必要时请求用户确认
- 注入输入、等待界面稳定、产出执行结果
- 追加式持久化逐步日志，支持回放与断点恢复
- 提供悬浮壳 UI：空闲时为顶部悬浮输入框，提交后同一面板变成状态条并从下方向下展开过程面板（任务、当前应用/窗口、动作时间线与结果），等待确认时显示确认卡片；全局快捷键呼出/暂停/急停；无主窗口、Dock 图标、全屏目标高亮 overlay 或菜单栏交互

### 1.2 非目标

- 语音输入输出
- 实时视频流、亚秒级光标控制
- 进程级注入（`background`）：首版只做 `dry_run` 与 `drive`
- 本地大模型推理（本地小模型兜底列入后续项，见 §14）
- 在服务端保存会话状态（服务端无状态，不保存提示词、消息或图像）

### 1.3 前提假设

- 单用户、单机、单显示器为默认场景；多显示器见 §14
- 首版只支持 macOS 13+，语言为 Swift 6 + SwiftPM；其他平台通过适配层补齐属后续项
- 模型为 35B 总参 / 3B 激活的视觉 MoE，具备结构化输出约束能力
- MacBook 与 Spark 网线直连（1 GbE 以上），单步上传 60–150 KB 图像，传输耗时不是瓶颈

## 2. 运行时拓扑

### 2.1 分层与模块

```
┌─────────────────────────────────── MacBook 10.10.10.2 ───────────────────────────────────┐
│                                                                                          │
│  GammaSkydivePlatform（macOS 适配层）                                                    │
│  ┌──────────────────┐ ┌──────────────────┐ ┌──────────────────┐ ┌────────────────────┐  │
│  │ ScreenCapturer   │ │ AX.swift         │ │ Input.swift      │ │ InputTap.swift     │  │
│  │ 4fps 采集/变化门控│ │ 元素提取与编号    │ │ 事件规划+注入    │ │ 用户优先/急停      │  │
│  │ 心跳帧/环形缓冲   │ │ 限深4000/限时800ms│ │ dry_run / drive  │ │ 双Esc/中断检测     │  │
│  │ 整窗打码          │ │                  │ │                  │ │                    │  │
│  └────────┬─────────┘ └────────┬─────────┘ └────────┬─────────┘ └────────────────────┘  │
│           │ Frame + JPEG       │ ElementTable       │ OSEvent                           │
│           ▼                    ▼                    ▼                                    │
│  GammaSkydiveCore（纯逻辑，不碰系统 API）                                                │
│  ┌───────────────────────────────────────────────────────────────────────────────────┐  │
│  │ Frame / Elements ──► PromptBuilder ──► ChatRequest ──► ModelTransport（协议）       │  │
│  │                         │ system: 规则 + DSL 语义 + caps                             │  │
│  │                         │ user: 任务 + [elements] + [history] + [notes] + image      │  │
│  │                         │ 参数: temperature/top_p/max_tokens/enable_thinking 可配   │  │
│  │                         │ guided_grammar = ActionsGrammar.ebnf                       │  │
│  │                                                                                     │  │
│  │ CompletionLineBuffer ◄── StreamChunkMapper ◄── Loop ◄── CompletionEvent             │  │
│  │   按 \n 切完整行            SSE delta/finish/usage   │                               │  │
│  │   finish_reason=length 丢尾   /error/[DONE]           ├─ LineParser → validate       │  │
│  │                                                       ├─ SafetyGate → ActionRunner │  │
│  │ VerifyParser ◄── CompletionResult                     ├─ session.history / notes   │  │
│  │   ok/reject/unknown                                   ├─ no_progress 守卫           │  │
│  │                                                       └─ Recorder → steps.jsonl     │  │
│  └───────────────────────────────────────────────────────────────────────────────────┘  │
│                                    │ ChatRequest                                          │
│                                    ▼                                                     │
│  GammaSkydiveTransport                                                                    │
│  ┌───────────────────────────────────────────────────────────────────────────────────┐  │
│  │ ModelClient: POST /v1/chat/completions（流式 + 非流式校验）                       │  │
│  │ local 网关 / cloud OpenAI 兼容端点 · ResolvedEndpoint 统一解析                    │  │
│  │ SSEParser 字节切行 · [DONE] · 流内 error · X-Model-Version                        │  │
│  │ 429/503 指数退避（默认 3 次）· 504 降 max_tokens 重试一次 · 取消/断连             │  │
│  └───────────────────────────────────────────────────────────────────────────────────┘  │
│                                    │                                                      │
│  GammaSkydiveCLI / GammaSkydiveShell / SelfCheck                                         │
│  ┌───────────────────────────────────────────────────────────────────────────────────┐  │
│  │ gamma-skydive: run / doctor / config check / bench / replay                       │  │
│  │ gamma-skydive-shell: 悬浮输入/进度/确认面板、全局快捷键                            │  │
│  │ self-check: 纯逻辑自检（不依赖 XCTest）                                           │  │
│  └───────────────────────────────────────────────────────────────────────────────────┘  │
└──────────────────────────────────────────┬───────────────────────────────────────────────┘
                                           │ HTTP/SSE，网线直连
                                           ▼
┌────────────────────────────────── DGX Spark 10.10.10.1 ──────────────────────────────────┐
│  gateway :8080（无状态）                                                                  │
│  鉴权/限流/并发槽 4/字段白名单/请求体与图片校验/guided_grammar 映射/SSE 透传/取消上游      │
│  ──► vLLM 127.0.0.1:8000（Qwen4-35B-A3B NVFP4，max-model-len=8192，prefix cache，xgrammar）│
└──────────────────────────────────────────────────────────────────────────────────────────┘
```

关键点：采集与推理**解耦**。采集按 4 fps 常驻运行，每帧过 256×160 亮度网格做变化门控；模型每次只取"此刻最新帧"，不发起截图请求。执行模式首版只有 `dry_run` 与 `drive` 两种，进程级注入（`background`）留到后续版本。提示词、文法、动作解析与校验、`done` 校验与会话笔记全部在客户端；服务端只做原始模型调用网关。

### 2.2 一次任务时序

```
Loop（客户端）                                                        gateway :8080        vLLM
  │                                                                      │                 │
  │ capture.latest + elements.build                                       │                 │
  │ PromptBuilder.stepRequest                                             │                 │
  │── POST /v1/chat/completions（stream=true, guided_grammar）──────────►│──转发+grammar映射►│
  │◄─ SSE: delta.content / finish_reason / usage / [DONE] ───────────────│◄────────────────│
  │                                                                      │                 │
  │ CompletionLineBuffer 逐行切分                                         │                 │
  │ 每行: parse → validate(caps/元素/坐标) → SafetyGate → 执行 → 写历史   │                 │
  │ 空回复: temperature=0 重试一次                                        │                 │
  │ 流内 error/断连: 记 FAILED: stream_error，下一步重新观测              │                 │
  │                                                                      │                 │
  │ 遇到 done "总结": 停止当前流                                          │                 │
  │ DoneGuard 检查总结文本: 命中未过关/失败/超时/结算或指标未达标          │                 │
  │   → 记 rejected_done（跳过 verify，notes 前置矛盾提示，计入 blockedDones）│              │
  │ 指标/结算型 done 缺成功标记 → 即使 verify 关闭也发 verify，仅 ok 通过  │                 │
  │── 非流式 POST /v1/chat/completions（text+before+after, temp=0,       │                 │
  │   verify EBNF, max_tokens=64）───────────────────────────────────────►│──转发──────────►│
  │◄─ JSON: choices[0].message.content ──────────────────────────────────│◄────────────────│
  │ VerifyParser: ok / reject / unknown                                   │                 │
  │   ok        → 写记录，status=done，结束                               │                 │
  │   reject    → 记 FAILED: verify_failed，notes 前置“验证驳回”，下一步  │                 │
  │   unknown/异常 → fail-open，按通过处理                                │                 │
  └──────────────────────────────────────────────────────────────────────┴─────────────────┘
```

## 3. 模块与目录

落地目录（Swift Package，target 名即模块名）：

```
client/
  Package.swift
  Sources/
    GammaSkydiveCore/        # 纯逻辑，不碰系统 API
      Config.swift           # config
      Geometry.swift         # 坐标换算
      Frame.swift            # frame、帧哈希
      FrameGate.swift        # capture 的变化门控（256×160 亮度网格）
      Elements.swift         # elements
      DSL.swift              # dsl：解析、校验、序列化
      EventPlan.swift        # input 的纯规划部分（动作 → OSEvent）
      Safety.swift           # gate、KillSwitch、InputArbiter
      Protocol.swift         # chat completions 线协议（ChatRequest / CompletionEvent / CompletionResult / ActionResult / StepRecord）
      Prompt.swift           # prompt：动作生成与 done 校验的 messages 组装
      ScreenshotGrid.swift   # prompt：可选截图坐标网格叠加（CoreGraphics/ImageIO）
      DriftCompensator.swift # loop：坐标动作执行前的屏幕平移补偿（CoreGraphics/ImageIO）
      CoordinateRefiner.swift # loop：像素坐标动作（单点动作与 drag 首末点）执行前的局部放大二次确认（CoreGraphics/ImageIO）
      ActionsGrammar.swift   # prompt：动作 DSL 与校验 verdict 的 EBNF
      CompletionStream.swift # prompt：流式文本行缓冲（按 \n 切完整行、finish 处理）
      VerifyParser.swift     # prompt：解析 ok / reject / unknown
      DoneGuard.swift        # loop：done 结论文本自相矛盾守卫（否定结果短语、结算语境与未满分指标匹配）
      SSE.swift              # stream：SSE 分帧 + StreamChunkMapper
      Bench.swift            # bench：stepbench / arenabench 的 manifest、评分、报表
      BenchEvents.swift      # bench：事件日志增量读取与通用观察事件格式化
      Session.swift          # session
      SessionClock.swift     # 单调时钟
      Loop.swift             # loop：主循环、解析校验、笔记、重试
      Recorder.swift         # recorder
    GammaSkydivePlatform/    # macOS 适配层
      ScreenCapturer.swift   # capture
      AX.swift               # ax
      Input.swift            # input 注入 + executor
      InputTap.swift         # 用户优先与急停
      OpenTarget.swift       # open 语义
    GammaSkydiveTransport/
      ModelClient.swift      # transport：local /v1/chat/completions 与 cloud /chat/completions 流式与非流式
    GammaSkydiveCLI/
      CLI.swift              # gamma-skydive 入口
      BenchRunner.swift      # bench 子命令：逐 case 发 /v1/chat/completions、评首动作
      ArenaBenchRunner.swift # bench --arena：完整任务跑客户端循环、评 outcome
    GammaSkydiveShell/
      main.swift             # gamma-skydive-shell 入口、隐藏主菜单、信号处理
      ShellController.swift  # 任务生命周期、确认桥接、状态/时间线、热键与位置记忆
      FloatingPanel.swift    # 非激活 NSPanel：悬浮输入 / 进度 / 确认 UI
      HotKeys.swift          # Carbon 全局快捷键
    SelfCheck/               # 自检二进制（不依赖 XCTest）
```

| 模块 | 职责 | 平台相关 |
|---|---|---|
| `capture` | 屏幕采集、变化门控、时间戳、环形缓冲、排除应用整窗打码 | 是 |
| `ax` | 可交互元素与边界框，只读、限深 4000 节点、限时 800 ms | 是 |
| `elements` | 元素表生成与编号，执行时重读校验，产出 `stale_target` | 否 |
| `transport` | 认证、请求、SSE、超时；429/503/504 退避重试与 504 降 `max_tokens` 重试 | 否 |
| `stream` | SSE 分帧（CRLF、多行 `data`）与 chunk 映射为 `CompletionEvent`（`delta.content` / `finish_reason` / `usage` / `error` / `[DONE]`） | 否 |
| `prompt` | 装配 chat `messages` 与 `guided_grammar`；`done` 校验请求与 verdict 解析；流式行缓冲 | 否 |
| `dsl` | 语法、参数校验、坐标换算 | 否 |
| `input` | 动作 → `OSEvent` 纯规划、系统注入、按住状态与释放 | 是 |
| `gate` | 允许/确认/拒绝规则 | 部分 |
| `executor` | 鼠标键盘注入、稳定期 | 是 |
| `loop` | 步进、终止、恢复；提示词组装、逐行解析、空回复重试、`done` 文本守卫与校验、`say` 笔记维护；可选坐标动作执行前局部放大二次确认与帧漂移补偿 | 否 |
| `session` | 状态、输入锁、断线续跑 | 否 |
| `recorder` | JSONL 追加、回放 | 否 |
| `shell` | 悬浮输入框与下拉进度/确认面板、全局快捷键、壳窗口截图与共享排除、面板位置记忆 | 是 |

### 3.1 命令行入口

可执行文件名 `gamma-skydive`，放在 `GammaSkydiveCLI` target：

| 命令 | 作用 | 关键参数 |
|---|---|---|
| `doctor` | 检查屏幕录制 / 辅助功能 / 事件投递权限；local 探测 `/healthz`、`/readyz`，cloud 显示 endpoint、模型名与 api key 是否已配置且不探测 healthz/readyz | `--config PATH` |
| `config check` | 加载并校验配置，打印生效值（含 active endpoint、cloud base_url/model、`prompt.*` 与 `transport.retries`），不打印 api key | `--config PATH` |
| `run` | 跑一个任务 | `--task TEXT`、`--mode dry_run\|drive`、`--yes`、`--config PATH` |
| `bench` | 冻结截图上复放单步，评第一个动作与首动作延迟；加 `--arena` 时跑完整任务并评结果 | `--manifest PATH`、`--runs N`、`--case NAME`、`--json`、`--config PATH`、`--arena`、`--mode dry_run\|drive`、`--yes` |
| `replay` | 按步打印已记录会话 | `<session>`、`--config PATH` |

- `drive` 必须带 `--yes` 才允许真实注入；默认 `dry_run`
- 服务端 token 不写入配置，只读环境变量 `GAMMA_SKYDIVE_TOKEN`（local 端点 `Authorization: Bearer`）；cloud 端点 API key 同样不写入配置，只读环境变量 `GAMMA_SKYDIVE_CLOUD_API_KEY`；`transport.endpoint=cloud` 且该变量缺失或为空时，在建立模型客户端前报错并返回非零退出码，不回退 local
- 参数写法：`--key value`，也接受 `--key=value`；布尔开关（如 `--yes`）不吞掉后面的参数
- 退出码：`0` 任务 `done`、检查通过或 bench 全过，`1` 失败/未完成，`2` 用法错误
- 另一个可执行目标 `self-check` 跑纯逻辑自检，见 §13
- 另一个可执行文件 `gamma-skydive-shell`（`GammaSkydiveShell` target）提供悬浮壳：`gamma-skydive-shell [--config PATH] [--mode dry_run|drive] [--full-access]`
  - 默认模式取 `config.input.mode`，`--mode` 覆盖；面板内 mode 按钮可按会话切换 `dry_run` / `drive`（`drive` 以橙色描边标出，面板提交即视为用户发起并确认真实注入，不需要 CLI `--yes`）
  - `--full-access` 全权模式：所有走 `Confirm` 的规则自动允许，不弹确认卡片，时间线与日志记 `全权模式自动允许：<prompt>`；`Deny` 规则不受影响。面板 mode 按钮显示 `<mode>·全权`，会话起始行追加 `全权模式`
  - 空闲悬浮输入框：Enter 提交、Shift+Enter 换行、Esc 收起面板；`⌥Space` 呼出/收起/开始新任务，`⌥.` 暂停/恢复（暂停满 1 s 后再按恢复）
  - 提交后同一面板变成状态条并向下展开过程面板，显示状态、步数、耗时、任务、当前应用/窗口、动作时间线（`act` / `note` / `verify` 等）与最终结果；完成后出现「新任务」。执行中面板叠加移动光带与流动描边高亮，暂停/确认/结束后停止
  - 面板左侧握把（全部状态可见）与状态栏/标签/确认卡片空白处可拖动；执行中面板保持点击穿透，不接收拖动；位置记忆到 `UserDefaults` 键 `gamma.skydive.shell.x` / `gamma.skydive.shell.top`，保存左上角 x 与 maxY；右键菜单可重置位置或退出
  - 无 Dock 图标（`NSApp.setActivationPolicy(.accessory)`，`NSPanel` 为 `.nonactivatingPanel` 且不使用 `.main` 角色）；安装隐藏主菜单以支持面板输入框中的 Cmd+A/C/V 等编辑快捷键
  - `bench` 默认只发 `/v1/chat/completions`、不注入输入；`bench --arena` 驱动完整主循环，`drive` 时必须带 `--yes`。manifest、评分与结论文档见 `docs/bench.md`

## 4. 数据结构

字段名为契约，实现须一一对应。

### 4.1 Frame

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | string | 帧标识 `f_<seq>`，与元素表绑定，只用于本地日志 |
| `seq` | int | 会话内单调递增，从 1 开始 |
| `ts` | int | 采集时刻，毫秒；起点为 `session.create`，单调不回退 |
| `width` / `height` | int | 编码图像素尺寸，长边 ≤ 1280（服务端硬上限 1600） |
| `display` | object | `{id, x, y, width_pt, height_pt, scale}`：显示器索引、全局点坐标原点、逻辑尺寸与缩放（Retina 为 2） |
| `image` | bytes | 降采样后的编码图，JPEG q70 |
| `changed_rect` | [x, y, w, h]? | 相对上一帧的变化区域（帧像素）；`[]` 表示心跳帧，`null` 表示首帧或变化区域未知 |
| `heartbeat` | bool | 本帧是否由心跳定时补发，不代表内容变化 |
| `hash` | string | 图像内容指纹，仅用于无进展检测，不参与变化门控 |

变化检测：每帧采样 256×160 亮度网格，任一点差值 > 6 判为变化，取所有变化点的外接矩形作为 `changed_rect`。无变化时按 `capture.heartbeat_s` 补发心跳帧，保证模型不会停留在旧画面上验证。`capture.ring_size` 帧同时保留在环形缓冲中，供 stale 判定与 `verify` 取动作前后帧。

壳自身窗口不进入帧：`ScreenCapturer.start` 在构造 `SCContentFilter` 时用 `excludingWindows` 排除 `capture.excluded_window_ids` 提供的窗口（壳返回自身 panel 的 `windowNumber`），同时壳面板 `sharingType = .none`；因此壳不触发变化门控，也不会影响 `changed_rect` 或无变化检测。

### 4.2 Element

| 字段 | 类型 | 说明 |
|---|---|---|
| `id` | int | 本表内编号，从 1 开始 |
| `pid` | int | 所属进程，执行时校验 |
| `role` | string | `button` / `textfield` / `menubaritem` / `menuitem` / `link` / `checkbox` / `cell` / `row` / `image` … |
| `label` | string | 可读标签，截断到 64 字符；自身无 `title` / `description` / `identifier` 时回退取子节点文本（最多两层） |
| `value` | string | 当前值，截断到 60 字符；`secure=true` 时恒为空；文本类控件按 `ElementRole.displayValue` 剥掉开头重复的 `AXPlaceholderValue` 及零宽填充字符；终端（`com.apple.Terminal`）前台窗口的 `textarea` 是例外，保留 `displayValue` 结果末尾最多 4000 字符并去掉首尾空白 |
| `box` | [x, y, w, h] | 截图像素坐标 |
| `center` | [x, y] | 盒子中心，截图像素；写入提示词只发这一对 |
| `enabled` | bool | 是否可交互 |
| `secure` | bool | 是否密码/安全输入框 |
| `window` | string | 所属窗口标题（截断） |
| `focused` | bool | 是否为当前焦点控件（与系统 AX 焦点元素比较） |

元素表与生成它的那一帧**强绑定**。表结构：

```
ElementTable { id: string, frame_id: string, built_ts: int, elements: [Element] }
```

三条规则：

- 表中的编号只在该 `frame_id` 有效，`table_id` 由 `frame_id` 派生，不做全局编号。
- 截断后按阅读顺序重新编号：先按窗口顺序，窗口内按 `box.y` 每 8 px 分桶成行，同一行按 `box.x` 升序，同位置再按面积降序、角色与标签定序。截断仍按「焦点窗口优先、面积降序」选候选，编号本身不按面积排列，避免文本变宽等面积变化造成整表编号跨帧抖动。
- 遍历按窗口顺序、窗口内广度优先：先从当前窗口（`AXFocusedWindow`，缺失时取 `AXWindows` 的第一个）走完，再依次走后台窗口；每个窗口内部先取窗口层控件，再逐层下探。`ax.budget_ms` 到点或 `ax.max_nodes` 用尽即停，最多收 `ax.max_elements × 2` 条候选（留给去重），最终表最多 `ax.max_elements` 条。应用刚启动还没有窗口时，最多重试 3 次、每次间隔 150 ms；单次 AX 调用超时设为 250 ms，避免卡在忙的应用上。行、单元格这类自身没有名字的节点，标签取子节点文本；回填另有 250 ms 预算，没赶上就留空。某个窗口在预算内没找到任何可用控件（且不是被 `ax.max_nodes` / 时间截断）时，把「该窗口无控件」按 `ax.no_controls_ttl_ms` 缓存，期间直接返回空表，避免每步都为画布类应用白等 800 ms；一旦读到控件或窗口标题变化即失效。
- 前台应用优先按系统级 AX 的 `AXFocusedApplication` 取 PID，再回退 `NSWorkspace.frontmostApplication`：主线程阻塞在采集等待时 `NSWorkspace` 的前台应用可能滞后，导致截图已是新应用而元素表仍是旧应用的树。
- 遍历前对目标进程提升 `AXEnhancedUserInterface`（每个进程首次构建元素表时检查一次，未开启则设为 true 并等待 300 ms 让 Chromium/Electron 异步建树）：Chromium 类应用（浏览器与 Electron 客户端）只有在该标志为 true 时才填充 Web/内容无障碍树，否则表里只剩原生外壳，网页或聊天消息内容对模型不可见。
- 浏览器（`com.google.Chrome` / `com.apple.Safari` / `com.microsoft.edgemac` / `com.brave.Browser` / `com.vivaldi.Vivaldi` / `company.thebrowser.Browser` / `org.chromium.Chromium`）按窗口过滤：含 `AXWebArea` 的窗口只保留 `AXWebArea` 子树内的元素，标签页、书签栏、扩展、地址栏与后退/前进/刷新按钮不进表；不含 `AXWebArea` 的窗口（如 Chrome 的「保存」「打印」原生面板）保留全量元素表；存在焦点窗口且其产生了元素时只保留焦点窗口的元素，丢弃后台浏览器窗口，避免用户其它 Chrome 窗口污染当前任务。窗口内没有 `AXWebArea` 元素时回退为该窗口全量元素表。Chrome 实测已能通过 `AXWebArea` 暴露网页链接、按钮、静态文本与价格，`cmd+p` 后的原生保存窗口能暴露文件名输入框与「Save」按钮。
- 同一控件被暴露多次时只保留一条：标签（`label`，为空时取 `value`）相同、且较小盒子的 80% 以上被另一盒子覆盖，视为同一个控件；保留顺序为 可编辑/可点击控件 > `cell` > `row` > 静态 `text`。典型来源是访达侧栏的 `row` + `cell` + 文本三份回声；不去重会占掉三分之一以上的 `ax.max_elements`。标签回填之后会再折叠一次：行/单元格从子节点继承标签后才与内部的链接、静态文本成为同标签重叠项，此时保留更可操作的那条（`link` > `cell` > `row` > `text`）；Safari 网页表格里同一行的 `AXCell` 与 `AXLink` 就是这样折叠成一条 `link` 的。
- 图标视图里的文件是 `AXImage`：带非空标题（或描述）且暴露 `AXOpen` / `AXPress` 时进表，`role` 记为 `image`。列表视图里的同名文件则是 `cell`。
- 终端（`com.apple.Terminal`）前台窗口的 `textarea` 是覆盖整个回滚缓冲的 `AXTextArea`：输出变长后其 `AXFrame` 顶部会超出屏幕（坐标越界），`frame.mapping.toShot` 会拒绝整个节点导致文本区不进元素表；提取时先把该节点 frame 裁剪到 `frame.mapping.display` 的可见范围再换算截图坐标，`value` 保留末尾最多 4000 字符（见字段表），让模型能从元素表直接读到最新命令输出。
- 应用菜单栏追加在窗口元素之后：从目标应用根节点读取 `kAXMenuBarAttribute`，收录全部顶层 `AXMenuBarItem`（`role=menubaritem`，`label` 取 `AXTitle`）以及当前已展开菜单里的 `AXMenuItem`（`role=menuitem`，`label` 取 `AXTitle`，快捷键部分保留并截断到 64 字符；空标题的分隔符/隐藏项跳过）。未展开菜单的 `AXMenu` 无有效 frame，遍历时不展开其子树；已展开菜单沿 `AXMenu → AXMenuItem` 最多下探 6 层；菜单栏提取先于窗口遍历执行，使用独立时间预算 100 ms 与节点上限 `min(ax.max_nodes, 400)`，不受窗口遍历耗时或已用节点数影响（窗口遍历耗尽 `ax.budget_ms` / `ax.max_nodes` 时，只要菜单栏自身预算未耗尽仍会进表），并按与窗口元素相同的 `frame.mapping.toShot` 换算截图坐标；`value` 为空、`window` 为空、`secure=false`、`focused=false`。菜单栏元素的窗口序号排在所有窗口之后（`windowIndex = 窗口数`），因此编号与 `ax.max_elements` 截断中只使用窗口控件之后剩余的配额，不挤占窗口元素；菜单栏遍历使用独立节点计数与时间预算，`noControls` 缓存仍只按窗口元素的数量与截断状态判定；浏览器窗口过滤也不作用于菜单栏项。
- 执行元素动作前必须重读该元素，`pid` / `role` / `label` / `box` 任一变化即返回 `stale_target`，不注入任何事件。`label` 为空表示「没读到」，不判 stale。
- 元素已消失同样返回 `stale_target`；不允许用表里记住的坐标回退执行。

`box` 仅供客户端内部点击与执行使用；写入提示词元素表时只发中心点，格式见 §7.4。

### 4.3 提示词与请求组装

客户端每步发 `POST /v1/chat/completions`（cloud 端点为 `POST {transport.cloud.base_url}/chat/completions`），请求体由 `PromptBuilder.stepRequest` 生成，经 `ResolvedEndpoint.prepare` 按端点补齐字段：

- `messages[0]`：`role=system`，固定规则 + 动作 DSL 语义 + 当前 `caps`（跨步不变，利于 prefix cache）
- `messages[1]`：`role=user`，`content` 数组 = 1 个 `text` part + 1 个 `image_url` part（JPEG base64 data URL；`prompt.coordinate_grid=true` 时上传前由 `ScreenshotGrid` 按 `prompt.coordinate_grid_interval` 叠加坐标网格，尺寸不变）
- `text` part 结构：

```
任务：<task>

[elements]
#1 button "保存" @820,78
...（按 prompt.max_elements 截断，超出时末行标注「共 N 个元素，仅列出前 M 个」）

[history]
12 click #7 [button "保存" @820,78] -> ok
...（取最近 prompt.history_limit 条）

[notes]
<≤800 字符，空则为 (无)>
```

- 请求字段：`messages`、`temperature`、`top_p`、`max_tokens`、`stream=true`、`chat_template_kwargs: {"enable_thinking": <prompt.thinking>}`（默认 `false`；`done` 校验请求恒为 `false`）、`guided_grammar: ActionsGrammar.ebnf`、`stream_options: {"include_usage": true}`；`local` 端点不发 `model`，`cloud` 端点附加 `"model": "<transport.cloud.model>"`；两种端点都不发 `n` / `response_format` / `guided_decoding` / `logprobs` / `structured_outputs`
- 默认参数来自 `prompt.*`：`temperature=0.1`、`top_p=0.9`、`max_tokens=512`、`max_elements=120`、`history_limit=8`、`coordinate_grid=false`、`coordinate_grid_interval=100`、`thinking=false`
- system 规则包含多步骤推进与收尾约束（未完成全部要求不得 `done`；完成信息收集后若任务还要求发送/提交/转告，必须继续操作对应应用；任务文本已说明当前状态完成并要求输出 `done` 时直接输出 `done`，不要为了确认再点保存、提交或加入类按钮）、动作语义（`move` 移动鼠标到目标悬停、`drag x1 y1 x2 y2` 直线拖拽、`drag x1 y1 x2 y2 x3 y3 ...` 带中间点拖拽（连续曲线），总点数最多 32，按住鼠标依次经过各点（提示词不附固定数字坐标示例）、截图到动作执行之间存在延迟，动态画面或镜头滚动时以最新截图重新定位且不要把旧截图的像素位置直接照搬、`focus #N` 只聚焦不点击不输入、`point` 只做位置高亮不移动鼠标不点击；system 规则保持通用，不写具体 case 的文案）、浏览器只操作网页内容并使用页面搜索框、在列表/搜索结果页用正数像素 `dy`（示例 300–600）的 `scroll` 查看后续条目而不点进详情页、`press cmd+[` 返回上一页、按截图坐标点击元素表未列出的控件、元素编号只能取当前 `[elements]` 中列出的编号（不得复用上一帧或编造编号，也不得写成 `#0`）、用 `say` 逐条记录截图中明确可见的条目且不得编造或混拼、`say` 会覆盖原笔记、按页面从上到下的顺序累积条目（每滚动一次先补录新出现的条目，不用后面的条目替换前面的，达到数量后停止滚动）、笔记与待发送消息保持简洁（每条只写序号、截短标题、价格与评分，总长 ≤ 300 字）、点击输入框后即使提示 `NO EFFECT` 也可继续 `type "内容"`、输入框为 `textfield` / `textarea` / `searchfield` 时用 `click #N` 后 `type "内容"` 并用 `press enter` 发送、带 `(focused)` 的控件当前已有输入焦点可直接 `type "内容"` 不必再点、目标会话未打开时先点击消息列表或搜索结果中的会话条目，聊天窗口已打开时直接输入底部输入框而不要点击窗口顶部的聊天标题/联系人名/头像等操作原则、Preview 调整亮度/饱和度用 `alt+cmd+c` 打开「调整颜色」面板（勿点检查器/旋转/移除背景）拖动曝光/饱和度滑块后 `cmd+s` 保存、访达逐个重命名后选中项可能仍是刚改名的文件（改下一个前按最新截图与元素表确认，批量改名可在终端用单条 `for` 命令）、每一步都必须包含操作界面的动作、勿连续多步只输出 `say`、终端先看截图底部当前输入行（已显示完整命令或正在等待执行只按 `press enter`，勿再 `type` 或 `ctrl+u`；输入行为空勿按 `ctrl+u`，无效果也勿重复按；终端停在续行提示（如 `for>`、`cmdand for>`）或引号未闭合时先 `press ctrl+c` 中断回到普通提示符；只有普通输入行确实粘着残留文字并出现 `command not found` 才按一次 `press ctrl+u`，下一步把整条命令放在一个 `type "..."` 里输入并紧接着 `press enter`，尽量同一步完成，勿拆成多次 `type`、带换行或反复叠加输入；找文件用 `mdfind -name` 或 `find ~/Desktop`，勿 `find /`；写剪贴板用 `printf '%s' '内容' | pbcopy`；执行后 `wait 1000` 查看输出；勿为简单任务安装第三方包）、读取 PDF 在终端用一条 `for f in 目录/*.pdf; do echo "=== $(basename "$f") ==="; osascript -l JavaScript -e 'function run(argv){ ObjC.import("PDFKit"); return ObjC.unwrap($.PDFDocument.alloc.initWithURL($.NSURL.fileURLWithPath(argv[0])).string); }' "$f" | awk 'NR<=13{ if(/@/)seen=1; print; next } /@/ && !seen { if(NR>14) print prev; print; exit } {prev=$0}'; done` 一次读取目录内全部 PDF（每篇输出前 13 行与邮箱行/跨行邮箱上一行，必须保留 `ObjC.import("PDFKit")` 且 `$f` 放在 JXA 单引号外，勿依赖 `pdftotext` 或第三方库）；终端 textarea 保留最新约 4000 字符可直接读取，不滚动终端、不依赖截图 OCR；第一作者取作者行最左边第一个姓名（忽略 →、*、上标等标记），邮箱按姓名拼音对应；生成或修改 `.xlsx` 直接在终端用 `osascript` 完成建表、写入与导出，不先 `open "Numbers Creator Studio"` 也不点 Numbers 界面：新建用 `set d to make new document`、`tell table 1 of sheet 1 of d`、`set value of cell "A1"`/`"B1"`/`"C1"` 写表头、数据从 `A2` 起逐行写、`export d to POSIX file "/完整路径/文件名.xlsx" as Microsoft Excel`（AppleScript 的 `A1` 导出后 Numbers 会在 xlsx 第一行附加表格名、表头落第 2 行、数据第 3 行起，校验兼容该 offset 1 布局）；值从 `[notes]` 原样写入，单位写 PDF 原文完整名称（含院系与学校全称，不简写），不改写邮箱；导出命令无输出、回到命令提示符即成功，下一步直接 `done`，勿反复 `press enter` 或重复执行命令；修改已有 `.xlsx` 时先 `osascript -e 'tell application "Numbers Creator Studio" to get name of every document'` 确认文档名，再 `osascript -e 'tell application "Numbers Creator Studio" to set value of cell "E3" of table 1 of sheet 1 of document 1 to "值或公式"'` 写每个目标单元格，最后 `osascript -e 'tell application "Numbers Creator Studio" to export front document to POSIX file "/完整路径/文件名.xlsx" as Microsoft Excel'` 覆盖导出），不要逐格点击界面；在 Numbers 界面里编辑已有 `.xlsx` 后按 `cmd+s` 不会写回原 `.xlsx`，填完表后同样要在终端执行一次上述导出命令覆盖目标文件（新建文件则写要保存的完整路径），提示 `ok` 后再 `done`（只填好单元格或只按过 `cmd+s` 还没导出时不能输出 `done`），也可用「文件」>「导出为」>「Excel…」导出；填完表格前不要打开终端或切换到其它应用，所有目标单元格填好、最后一个单元格按一次 `enter` 提交后下一步才 `open "终端"` 执行导出，不要反复点击已填好的单元格、不要重复按 `enter`、不要用 `cmd+s` 保存、也不要在导出前再检查表格，误提前切到终端先 `open "Numbers Creator Studio"` 回到文档；TextEdit 修改已有文档后必须 `cmd+s` 保存且标题栏不再显示「已编辑」；查找替换先点查找栏「替换」复选框展开两个输入框，上方为搜索框（可能残留旧搜索词）、下方为「替换为」框，用 `type #N` 整值写入要查找的词和新词、不要写反或重复追加，点「全部」后计数为 0 或正文改好即关闭查找栏直接保存，勿反复点「全部」「完成」或全选；Numbers 新建工作表用最顶部菜单栏的「插入」>「工作表」（或工作表标签栏左端加号），勿点窗口工具栏里的「插入」按钮（打开的是公式/求和下拉菜单）或右侧「复制工作表」，新表默认名如「工作表 1」，在右侧「工作表名称」文本框改名；新建表格默认带标题行和表头列，导出 xlsx 时左上角会多出一行表格名，填数据前先在右侧「表格」面板取消「标题行」「标题列」或确认表头与数据落在任务要求的单元格；新建工作簿可先 `press cmd+n` 选空白模板；计算合计/总和/平均值勿心算，用公式（如 `=SUM(A2:A20)`）或终端 `python3 -c`；Numbers 中从 xlsx 导入的时间列会被识别为日期/时间，直接对时间列 `SUM` 会显示「公式错误」，只填任务要求的单元格、不要修改任务没要求改的原有汇总单元格（即使显示公式错误），时间按小时求和用 `=SUM(HOUR(起始:结束))+SUM(MINUTE(起始:结束))/60` 再乘时薪（如 `=(SUM(HOUR(B3:B7))+SUM(MINUTE(B3:B7))/60)*F3`），也可直接填正确数值结果；单元格显示「公式错误」时点击该单元格直接 `type` 新公式再 `press enter` 替换；公式输入并按 `enter` 后若单元格已显示数值或「公式结果」说明已生效，不要再点击该单元格或公式编辑栏的「好」按钮，下一步直接 `open "终端"` 执行导出命令；表格单元格点击后即使提示 `NO EFFECT` 也可直接 `type`（单元格不在元素表时按截图坐标点击）；连续填一列时先点第一个目标单元格，之后 `type` + `press enter` 让选中项自动下移，不要重新按编号选下一格；单元格显示「正在编辑」时直接 `type` + `press enter`，不要再次点击；`done` 校验提示词要求结合动作记录与前后两张图逐项核对任务要求，任务未指定条目数量时以动作记录中实际读取并写入/导出的条目数为准、不得猜测或脑补屏幕上不存在的文件或条目，修改或保存本地文件的任务必须能在动作记录中看到保存/导出证据（如 `cmd+s`、导出覆盖目标文件），只改完界面没有保存时输出 `reject`；Numbers 表格任务必须能看到导出覆盖目标 `.xlsx` 的动作记录，Numbers 里的 `cmd+s` 不算保存到 `.xlsx`，只有 `cmd+s` 时输出 `reject`；任务要求拒绝/无法完成或任务文本明确要求输出 `fail` 时输出 `fail "原因"`，不得用 `done` 汇报失败原因；页面或任务有明确成功标准（过关、达到目标分数、至少正确若干次）而结算显示未达标、超时、失败，或显示 0 分、0 次正确时必须输出 `fail`，不能用 `done` 汇报成绩，即使任务文本要求看到结算画面就停下；`done` 校验提示词还要求：任务要求达成目标、通过测试或通关游戏关卡而截图显示未过关、失败、结算未达标、超时或结果明显未出现时必须输出 `reject` 并说明未达成项，不得因为动作记录结束或模型自称完成就输出 `ok`，结算画面显示未过关/失败/未达标/超时时即使动作记录看起来完整也输出 `reject`；即使任务文本只要求看到结算或结果画面就停下，只要结算或结果画面显示未过关、失败、未达标，或任务要求达成的结果指标（如正确率）明显未达任务要求，也必须输出 `reject` 并说明未达成项；仅展示得分 a/b（b 为满分或加分上限、任务未要求达到该分值）不能单独判为未完成，画面有任务要求的达成证据时可输出 `ok`；输出 `ok` 必须引用截图或动作记录中的明确完成证据，证据不足时输出 `unknown`
- system 规则另含本轮补充的 Chrome、TextEdit、终端与作者表约束：Chrome 用 `press cmd+l` 聚焦地址栏后输入网址（不要点右上角坐标）、打开密码管理用 `chrome://password-manager/passwords`、网页保存 PDF 用 `cmd+p` 后在原生「Save」窗口用 `cmd+shift+g` 输入绝对路径保存；TextEdit 修改后 `cmd+s` 直到「已编辑」消失、编辑后编号整体变化需按最新表操作、查找替换后可直接保存（查找栏可保持打开）、段落对齐在光标已位于标题段落时直接点「居中对齐」且不反复点击正文、字体用 `cmd+t` 或终端 `textutil -convert txt` + `textutil -convert rtf -font "Times New Roman"`、导出 PDF 点最顶部菜单栏「文件」>「导出为PDF…」且不点窗口左上角红黄绿按钮；终端递归复制用 `find ... -print0 | xargs -0 -I{} cp {} 目标/` 或 `-exec ... +`，不要用 `-exec ... \;`；作者表读完 PDF 后立即用一条 `type "osascript ..."` + `press enter` 建表导出，不要用 `say` 复述或输出空响应
- system 规则含坐标网格说明：当附图带坐标网格时，按网格刻度读取/换算目标坐标
- system 规则含通用目标优化规则：任务文本包含评分、等级、排名、可选的收集物/加分项，或要求尽可能拿高分/好成绩时，在完成全部必选要求的前提下应主动争取可选加分与额外目标、优化结果质量（减少多余或重复操作，避免浪费资源或时间），不要只做到刚好满足最低通过条件就停手；追求可选目标存在失败风险时，只在不影响必选目标完成的前提下进行（措辞通用，不写具体 case/应用/游戏名词）
- system 规则含终端、文件产出、长面板与重复失败自纠错通用约束：终端一次 `type` 只输入一条单行命令，不用多行 heredoc 或带换行脚本；命令失败或无输出先读终端输出再换方法、不原样重复同一条命令；不确定文件或目录位置时先用 `ls` 或 `mdfind -name` 确认真实路径再操作，不使用臆测路径；`say` 只是会话笔记、不代表任何界面或文件结果，任务要求创建/保存/导出文件时必须实际执行写文件或导出操作并确认结果，未实际产出并验证文件前不得 `done`、不得用 `say` 代替写文件；打开字体或选项面板后列表很长时用键盘输入或搜索定位目标项、或在终端用一条命令一次性完成处理，不反复滚动或盲点坐标；每步必须输出动作、不输出空响应，连续两步结果没有变化或连续失败时立即换一种方式（改键盘、改菜单、改终端），不原样重发同一个动作（措辞通用，不写具体 case 或文件名）
- 动作生成截图在 `prompt.coordinate_grid=true` 时由 `ScreenshotGrid.overlay` 叠加淡色坐标网格：按 `prompt.coordinate_grid_interval`（默认 100 px，校验范围 20–200）逐条画细线，并在每个网格刻度处标注像素值（上边缘/左边缘 `0`、`interval`、`2×interval`…；50 px 间隔 12 pt 字不重叠），重编码为 JPEG q70 且宽高不变；`done` 校验的双图不叠加；默认 `false` 时截图字节与未开启网格完全一致
- 单次请求最多 1 张图（`done` 校验为 2 张）；图片长边 ≤ 1280（服务端上限 1600）
- 可选坐标精修请求（`loop.coordinate_refinement=true` 且动作为带 `x y` 目标的 `click` / `double` / `right` / `move`，或像素坐标 `drag` 的起点与终点）：动作执行前另外发非流式 `POST /v1/chat/completions`（单点动作 1 次；`drag` 起点、终点各 1 次并行，一次动作最多 2 次），文案与文法独立在 `CoordinateRefiner.swift`（不改 `PromptBuilder.stepRules`）：每次 `messages` 为一条 `system`（通用坐标核对规则，不含任何 case 原文）+ 一条 `user`（`text` 说明当前点/端点、放大倍数与裁剪左上角对应原图坐标 + 1 张裁剪放大图 `image_url`），`temperature=0`、`max_tokens=32`、`chat_template_kwargs.enable_thinking=false`、`guided_grammar` 只允许 `keep` 或两个整数；不带元素表、历史、笔记，也不改动动作生成请求
- `session` / `step` / `frame_id` 只进客户端日志，不发给服务端
- 图像不带尺寸字段：模型按解码后的 JPEG 像素理解坐标，元素中心点与图像同一坐标系；网格刻度与输出动作坐标均使用同一截图坐标系

完整字段与错误码见 `docs/server-skeleton.md` §4。

### 4.4 Action

```json
{"verb": "click", "target": {"kind": "element", "id": 7}, "button": "left", "count": 1}
{"verb": "type", "text": "42"}
{"verb": "type", "target": {"kind": "element", "id": 7}, "text": "42"}
{"verb": "append", "target": {"kind": "element", "id": 7}, "text": "42"}
{"verb": "select", "target": {"kind": "element", "id": 7}, "text": "每周"}
{"verb": "focus", "target": {"kind": "element", "id": 7}}
{"verb": "press", "chord": "cmd+shift+4"}
{"verb": "scroll", "target": {"kind": "point", "x": 640, "y": 360}, "dy": 300}
{"verb": "drag", "from": [100, 200], "to": [400, 500]}
{"verb": "drag", "from": [100, 200], "via": [[200, 100], [300, 100]], "to": [400, 200]}
{"verb": "open", "target": "Safari"}
{"verb": "done", "summary": "已把会议改到周五 10 点"}
```

### 4.5 ActionResult

| 字段 | 类型 | 说明 |
|---|---|---|
| `action_id` | string | `hash(session, step, line_index)`，用于去重 |
| `status` | string | `ok` / `error` / `skipped` / `denied` / `confirmed` |
| `error` | string? | 结构化错误码 + 一句说明，取值见 §11 |
| `via` | string | 实际执行路径：`ax-press` / `ax-focus` / `ax-insert` / `ax-value` / `ax-select` / `ax-select+commit` / `hid-events` / `workspace` / `dry-run` / `noop` |
| `ms` | int | 执行耗时 |
| `settled` | bool | 是否等到界面稳定 |

### 4.6 StepRecord（落盘）

```json
{
  "ts": 1797406720185,
  "session": "s_7f3a",
  "step": 12,
  "task": "把周报第三段数字改成 42",
  "frame": {"id": "f_0189", "seq": 189, "ts": 1797406719800, "hash": "ab12"},
  "table": {"id": "t_f_0189", "n": 120},
  "prompt_digest": "sha256:...",
  "model": "qwen4-35b-a3b@nvfp4@local",
  "raw": "click #7\ntype \"42\"\n",
  "actions": ["click #7", "type \"42\""],
  "results": [],
  "timing": {"capture_ms": 0, "upload_ms": 42, "ttft_ms": 260, "decode_ms": 190, "settle_ms": 0},
  "usage": {"prompt_tokens": 1024, "completion_tokens": 8, "total_tokens": 1032}
}
```

- `prompt_digest`：实际发出的 `ChatRequest` 按 sortedKeys 编码后的哈希
- `model`：优先取响应头 `X-Model-Version`，其次 chunk/响应体里的 `model`
- `raw`：本步收到的原始文本行拼接；`actions`：已执行动作行（通过校验的 `done` 行也计入）
- `timing`：`upload_ms` = 请求开始到首个流事件，`ttft_ms` = 请求开始到首个 `content`，`decode_ms` = 首个 `content` 到流结束；`capture_ms` 与 `settle_ms` 当前记 0
- `usage`：来自流式 `usage` chunk 或非流式响应，可能为空

### 4.7 SessionState

| 字段 | 说明 |
|---|---|
| `id` | 会话 ID |
| `task` | 原始任务文本 |
| `notes` | 会话笔记，≤ 800 字符；模型输出 `say "..."` 时整体更新为文本；客户端在检测到重复无效动作（含被拒绝的重复动作）、两步交替重复、纯 `wait` / `point` / `move` / `focus` 空转、当步只有 `say`、点到不可用元素、前台窗口变化或 `done` 校验驳回时，会在开头前置一条操作提示（含 `验证驳回：<原因>`（指标/结算型 `done` 缺少明确成功证据时为 `验证驳回：结果指标缺少明确成功证据…`）、`结论自相矛盾：done 文本显示任务未达成（<命中词>）…`、`当前窗口：<title>`、键盘路径、禁止原样重发、下一步须输出界面动作与收尾/导出提醒）；arenabench 配置 `event_log` 时每步还会前置 `观察：游戏事件：…`（见 §6） |
| `step` | 当前步数 |
| `history` | 最近 8 步的 `(a, r)` 文本：`a` 为动作原文加元素语义（如 `click #1 [button "保存" @820,78]`）；`r` 固定为 `ok` / `FAILED: <原因>`（含 `verify_failed`、`rejected_done`、`stream_error`）/ `DENIED: <规则>` / `DECLINED` / `parse_error: <细节>` / `BLOCKED: duplicate action ...`（重复守卫拒绝执行），动作后屏幕无变化时追加 `NO EFFECT: screen did not change` |
| `input_lock` | 是否持有输入锁 |
| `paused` | 暂停原因：`user_input` / `manual` / `sensitive_app` / `screen_locked` |
| `status` | `idle` / `running` / `waiting_confirm` / `paused` / `stopping` / `done` / `failed` |

## 5. 内部接口

签名为语言无关的语义约定，`*` 表示平台适配层实现。`ChatRequest` / `CompletionEvent` / `CompletionResult` 对应 `docs/server-skeleton.md` §4.2 的请求体、SSE chunk 映射与非流式响应。

```
capture.start(config) -> void
capture.latest(after: float, wait_ms: int) -> Frame | None   # 阻塞至有晚于 after 的帧；超时返回环内最新帧，缓冲为空才返回 None
capture.changed(since: float) -> bool            # 自 ts 起屏幕是否发生过变化（NO EFFECT 判定）
capture.quiet_for(ms: int) -> bool               # 自最近一次变化起是否已静默
capture.mark_action(ts: float) -> void           # 设定稳定期起点
capture.excluded_window_ids(provider: () -> [window_id]) -> void   # 采集时排除的窗口（壳自身 panel）
capture.stop() -> void

ax.extract(frame: Frame) -> list[Element]        # 失败或超出预算时返回空列表
elements.build(frame: Frame) -> ElementTable
elements.resolve(table: ElementTable, n: int) -> Element | Stale

prompt.step_request(task, caps, elements, history, notes, image, prompt) -> ChatRequest
prompt.step_request(..., temperature: 0) -> ChatRequest   # 空回复重试
prompt.verify_request(task, actions, before, after, max_tokens) -> ChatRequest
prompt.step_system(caps) -> str
prompt.step_user_text(task, elements, history, notes, prompt) -> str
verify.parse(text) -> ok(reason) | reject(reason) | unknown(reason) | None
coord_refine.crop(jpeg, center, radius) -> (crop_jpeg, region) | None   # 2×radius 窗口 clamp 到帧内，放大倍数额外受长边 ≤ 1600 限制
coord_refine.parse(text, region) -> keep | point(Point) | None          # 原图坐标 clamp 到帧范围；解析失败返回 None
coord_refine.request(task, point, verb, crop_jpeg, region) -> ChatRequest  # 非流式，temp=0，max_tokens=32，独立 guided grammar

transport.stream(req: ChatRequest) -> Stream[CompletionEvent]   # 流式：model/content/finish/usage/error/done
transport.complete(req: ChatRequest) -> CompletionResult        # 非流式：done 校验用
transport.cancel() -> void

stream.feed(line) -> list[SSEEvent]              # 按 SSE 分帧，只提交完整事件
stream.chunk_events(data) -> list[CompletionEvent]   # [DONE] / delta / finish / usage / error
line_buffer.feed(text) -> list[str]              # 按 \n 切完整行，去 \r、trim、跳空行
line_buffer.finish(finish_reason) -> list[str]   # stop 时 flush 尾行；length/None 丢弃尾行
dsl.parse(line: str) -> Action | ParseError
dsl.validate(action, caps) -> Ok | Reject

input.plan(action, mapping, held) -> list[OSEvent] | Reject   # 元素与文本目标先解析为点
input.post(events, mode) -> PostReceipt          # mode=dry_run 时只记录
input.release_all() -> void
input_tap.should_ignore(fn: (ObservedInput) -> bool) -> void   # 返回 true 直接判 .ignore（壳自身输入/控制热键）

gate.check(action, context) -> Allow | Confirm(prompt) | Deny(reason)
executor.run(action, frame: Frame, table: ElementTable) -> ActionResult
executor.pause(reason, at) -> void              # at 记录暂停时刻，恢复要据此判断已满 1 s
executor.resume() -> void                       # 仅由「暂停满 1 s 后再按 Esc」触发

loop.run(task: str, session) -> TaskResult
recorder.append(record: StepRecord) -> void
recorder.save(frame: Frame, elements: list[str]) -> void   # 帧图 + 该帧元素表原文
recorder.replay(session: str) -> Iterator[StepRecord]
```

`input.plan` 是纯函数，不碰系统；`input.post` 是唯一注入点，`dry_run` 与 `drive` 共用同一条规划路径，只是投递目标不同。`executor.run` 负责把这两步串起来，并维护 `held`。

`ObservedInput` 带 `modifiers: UInt64`（按键事件为 `CGEventFlags.rawValue`，非按键为 0）；`should_ignore` 在 `onEscape` 与 `InputArbiter` 之前判断，壳据此忽略自身 UI 输入与 `⌥Space` / `⌥.` 控制热键。

### 5.1 HTTP 接口

`run`、`bench`、`bench --arena`、`doctor`、`config check` 与悬浮壳统一经 `Config.resolveEndpoint` 解析 `ResolvedEndpoint`（`client/Sources/GammaSkydiveCore/Config.swift`），不各自拼接 URL 或认证头。

| endpoint | 推理请求 | 认证 | health/ready |
|---|---|---|---|
| `local` | `POST {transport.base_url}/v1/chat/completions` | `GAMMA_SKYDIVE_TOKEN` 非空时带 `Authorization: Bearer <token>` | `GET /healthz`、`GET /readyz`（doctor 自检；arenabench 启动前探测 `/readyz`） |
| `cloud` | `POST {transport.cloud.base_url}/chat/completions`（base 已含 `/v1`，构造时去除末尾斜杠，不重复拼 `/v1`） | 必带 `Authorization: Bearer <GAMMA_SKYDIVE_CLOUD_API_KEY>` | 无；doctor 与 arenabench 不请求 `/healthz`、`/readyz` |

客户端对 local 服务端只使用以下路径（旧 `/v1/step`、`/v1/plan`、`/v1/verify` 已从服务端移除，返回 404）：

| 方法 | 路径 | 调用位置 | 必要性 |
|---|---|---|---|
| POST | `/v1/chat/completions`（`stream=true`） | `loop.run` 每步动作生成 | 必需 |
| POST | `/v1/chat/completions`（非流式） | 解析到 `done` 且 `loop.verify_before_done=true` 时做前后帧校验；`loop.coordinate_refinement=true` 时对像素坐标动作（单点动作与 `drag` 首末点）做局部放大二次确认 | 条件 |
| GET | `/healthz` | `gamma-skydive doctor` | 仅自检 |
| GET | `/readyz` | `gamma-skydive doctor`、`gamma-skydive bench --arena` 启动前 | 仅自检 |

- `run` 启动前不探测 `/readyz`，直接发首步请求；服务端未就绪时表现为首个请求失败。
- 不使用 `/metrics`；规划（纯文本 chat 请求）未实现调用点。
- 流式请求带 `Accept: text/event-stream`，非流式带 `Accept: application/json`；cloud 端点请求体附加 `model`，local 不带 `model`。
- 非 2xx 抛 `InferenceError.http(status:body:)`，解析错误体 `{"error":{message,type,code}}`；429/503/504 可重试（`InferenceError.retryable`）。`ModelClient` 对 429/503 做指数退避（初始 0.5 s，最多 `transport.retries` 次，默认 3）；504 只重试一次且将 `max_tokens` 减半；400/401/413/404 不重试；流已输出 content 后不重试；网络 `URLError` 按 `network_error` 可重试；取消静默结束。
- 流内 `error` chunk（`data: {"error":...}` 后跟 `[DONE]`）抛 `InferenceError.stream`，`Loop` 记 `stream_error`。
- SSE 按字节切行并保留空行，空行是事件分隔符；保留跨块半行缓冲。`data: [DONE]` 结束读取并产出 `.done`；`usage` chunk 的 `choices` 为空数组，正常映射为 `.usage`；畸形 chunk 产出 `.error(code:"bad_chunk")`。
- 响应头 `X-Model-Version` 优先作为 `model`；chunk/响应体里的 `model` 作为兜底。
- local 端点设置了 `GAMMA_SKYDIVE_TOKEN` 时，`/readyz`/`/healthz` 同样携带；`doctor` 打印 `/readyz` 响应体；cloud 端点不提供 health/ready 路径。

## 6. 主循环

```python
def run(task, mode):
    session = session.new(task)                  # generation = uuid4()，stop() 换新值
    while session.step < MAX_STEPS and session.status == "running":
        wait_until_unpaused()
        frame = capture.latest(last_action_ts, wait_ms=1000)   # 优先取动作后的新帧；无变化时复用最新帧
        if frame is None:
            record_error("no_frame"); backoff(200); continue

        table = elements.build(frame)            # 绑定 frame.id
        base = prompt.step_request(task, caps, table.wire_lines, session.history,
                                   session.notes, frame.jpeg, config.prompt)
        for attempt in (0, 1):                   # 第二次 temperature=0
            request = base if attempt == 0 else base.with_temperature(0)
            lines = line_buffer()
            async for event in transport.stream(request):
                if session.generation_changed(): transport.cancel(); return stopped
                if event is content:
                    for line in lines.feed(event.text):
                        handle_line(line)        # 解析 / 校验 / 安全门 / 执行
                if event is error: raise stream_error
                if event is done: break
            for line in lines.finish(finish_reason):
                handle_line(line)                # 仅 finish_reason=stop 时 flush 尾行
            if no_valid_line and not executed and not stopped and not stream_failed:
                continue                         # 空回复用 temperature=0 重试一次
            break

        if pending_done: verify_and_finish()     # 见下
        record_step()
        if terminal_fail: return failed
        settle()
        check_no_effect_and_no_progress()
        check_repeat_guard()

def handle_line(line):
    action = dsl.parse(line)                     # 失败 → history: parse_error
    if unknown element -> history FAILED: stale_target; stop stream
    if invalid caps/bounds -> history FAILED: <why>; continue
    if duplicate action beyond repeat limit -> history BLOCKED: duplicate action ...; stop stream
    safety gate -> Deny/Confirm（Confirm 等待用户）
    if action is done -> pending_done; stop stream（不执行）
    if paused -> 等恢复；放弃本步剩余动作
    action = coordinate_refine(action)           # loop.coordinate_refinement=true 时，单点像素坐标动作与 drag 首末点；失败回退
    action = drift_compensate(action)            # loop.drift_compensation=true 时，最新帧平移修正
    result = executor.run(action, frame, table)
    if action is say -> session.notes = action.text
    history.append(action + element semantics, result.label)
    if result.error == stale_target -> stop stream
    if action is fail -> terminal_fail; stop stream
    if action.ends_step or actions_this_step >= max_actions_per_step -> stop stream
```

要点：

- 只执行**完整行**。空回复或只有无法解析的行：用 `temperature=0` 重试一次；仍无有效行计入静默步；本步只有 `say`（没有任何 `say` 之外的有效动作行）同样计入静默步。`finish_reason=length` 或缺失时丢弃未换行尾行，只有 `stop` 才 flush 尾行。
- `capture.latest` 优先返回采集时刻晚于 `after` 的帧；若屏幕没有变化、等待到 `wait_ms` 仍无新帧，则返回环形缓冲中的最新帧（动作没有引起画面变化时即动作前那一帧），只有缓冲为空才返回 `None`。这样静态页面不会因 `heartbeat_s` 与等待窗口同为 1 s 的竞态白丢一步。
- 坐标精修（`loop.coordinate_refinement`，默认 `false`；开启后对带 `x y` 目标的单点像素坐标动作 `click` / `double` / `right` / `move` 以及像素坐标 `drag`（含多点 `drag x1 y1 x2 y2 x3 y3 ...`）的起点与终点生效；`scroll` / `point`、元素 `#N` 寻址与语义动作不处理）：在动作交给 `runner.run` 前、漂移补偿之前，用 `ctx.frame.jpeg` 以目标点为中心裁出 `2 × loop.coordinate_refinement_radius`（默认 240，校验 100–600）像素窗口（窗口尺寸不超过帧，裁剪原点 clamp 到帧内；超出边缘时窗口贴边），按最多 3 倍放大（同时受长边 ≤ 1600 px 限制，实际倍数记入 `CropRegion.scale`）重编码为 JPEG（q0.8），随后单独发非流式 `model.complete`（`CoordinateRefiner.refineRequest`：`temperature=0`、`max_tokens=32`、`enable_thinking=false`、`guided_grammar=CoordinateRefiner.refineEBNF`，文案含任务文本、当前坐标、裁剪左上角对应原图坐标与放大倍数，通用措辞）。单点动作发 1 次请求；`drag` 通过 `CoordinateRefiner.refinableDragEndpoints` 取起点与终点，分别以各自为中心裁剪并各发 1 次 `complete`（并行发出、各自 4 s 超时，总墙钟约一个 4 s 期限；多点 `drag` 的 `via` 中间点保持原样，`replacingDragEndpoints` 只替换精修成功的端点），单个端点失败只回退该端点原坐标、不阻塞主流程。提示要求模型只输出 `keep` 或修正后的原图坐标 `x y`；`CoordinateRefiner.parse` 解析 `keep` 或两个整数并 clamp 到帧范围，任何空响应、非法格式、请求失败或超过 4 s 超时都静默回退原坐标。单点动作精修成功（坐标变化）时替换目标点并 `emit("coordinate_refinement: <旧x>,<旧y> -> <新x>,<新y>")`；`keep` 时 `emit("coordinate_refinement: keep <x>,<y>")`；跳过时 `emit("coordinate_refinement: skip decode_failed|timeout|request_failed|unparsable")`。`drag` 在两端结果都返回后按起点、终点顺序各发一条带标签的事件：`coordinate_refinement: drag start <旧x>,<旧y> -> <新x>,<新y>` / `drag start keep <x>,<y>` / `drag start skip <reason>`，终点同理使用 `drag end`。执行、历史、`actions` 与 `act` 日志均使用精修后（再经漂移补偿平移）的动作行；默认关闭时零开销、不额外发请求、行为与旧版完全一致。精修先于漂移补偿：精修以模型看到的帧为基准修正读数，随后漂移补偿把该坐标按模型帧到最新帧的平移量换算到当前屏幕。`CoordinateRefiner.cropToOriginal` 另提供把放大图像素坐标换算回原图坐标并 clamp 的纯函数，供自检与后续扩展使用。
- 坐标动作漂移补偿（`loop.drift_compensation`，默认 `false`；开启后仅对带屏幕坐标的动作 `click` / `double` / `right` / `move` / `drag` / `scroll` / `point` 生效，元素寻址与非坐标动作不受影响）：在动作交给 `runner.run` 前同步取一帧最新画面（`capture.latest(after: now, wait_ms: 0)`，非阻塞），若其 `ts` 不晚于模型帧、尺寸不一致或 JPEG 解码失败则放弃并 `emit("drift: skip <reason>")`。否则把模型帧与新帧都解码为灰度图（最长边 640，`DriftCompensator.grayImage`），做 2× 降采样金字塔 SAD 平移搜索：粗层全范围搜索（单轴最大位移 `loop.drift_compensation_max_px`，默认 400 px；重叠区域不足半幅的位移跳过），逐层细化到灰度图像素级，再折算回原始帧像素。仅当帧纹理（灰度标准差）≥2、最佳位移匹配代价低于零位移代价的 0.8 倍（`best < zero * 0.8`）、且单轴位移 ≥6 px 且 ≤ 上限时才应用：`drag` 的起点、全部 `via` 中间点与终点以及 `to` 坐标等所有屏幕坐标均平移并 clamp 到 `[0, width-1] × [0, height-1]`，其它字段保持不变；执行、历史、`actions` / `ctx.executedLines` / `ctx.sessionActions` 与 `act` 日志均使用平移后的动作行，并 `emit("drift: dx=<dx> dy=<dy> applied")`。位移低于 6 px（含静态画面）、置信不足、位移超过上限或纹理过低均放弃，分别 `emit("drift: skip below_min|no_confident_match|too_large|low_texture|size_mismatch|decode_failed|no_new_frame")`。默认关闭时零开销、行为与旧版完全一致。
- 边收边执行，一条执行完再处理下一行；`done` 挂起为 `pendingDone` 并停止当前流，`fail` 执行后挂起并停止当前流。
- `stale_target` 或超出 `MAX_ACTIONS`（`loop.max_actions_per_step`，默认 3，客户端本地截断）后停止取新动作，本步剩余输出只读不执行。模型引用了当前元素表中不存在的编号时（`#N` 无法在 `table` 中解析），历史记 `FAILED: stale_target`，并把「元素 #N 不在当前元素表中：只能使用 [elements] 里列出的编号，或改用 click x y 按截图坐标点击。」前置到 `notes` 供下一步纠偏。安全门的批量确认阈值仍用 `gate.actionsThisStep` 计数。
- 步骤边界：`open`、`wait`、`press return`、`press escape`、`done`、`fail` 执行完就停止本步剩余动作。打开应用、等待或提交按键之后界面必然要变，继续执行同一批动作会踩到旧界面。
- 历史写入给模型看的语义：动作原文后追加元素角色、标签与中心点（`click #1 [button "保存" @820,78]`），结果统一为 `ok` / `FAILED: <原因>` / `DENIED: <规则>` / `DECLINED` / `parse_error: <细节>`。字符串前缀是契约的一部分，模型据此区分「没做」和「做了但失败」。
- `say "..."` 更新 `session.notes` 为文本并 `emit("note: ...")`；不执行任何输入。
- 观察钩子：`Loop.Deps.stepObservation`（可选 `() -> String?`，默认 `nil`）在每步构造 `prompt.step_request` 之前调用一次；返回内容去掉首尾空白后非空时，以 `观察：<文本>` 前置到 `session.notes`（走既有 `prepend`，与其它提示共用 800 字符上限），当步空回复重试复用同一 `baseRequest` 不再调用；返回 `nil` 或空白时 notes 不变。`stepObservation` 为 `nil` 时主循环行为与旧版完全一致。arenabench 用 `BenchEventLog` 按字节 offset 增量读取 manifest `event_log` 的新增完整行（末尾半行缓冲、截断/重建重置 offset），经 `BenchEvents.describe` / `BenchEvents.merge` 合并为 `游戏事件：…`，契约见 `docs/bench.md` §3.2/§3.3。
- 每步只上传一张图；历史只传文本。元素表在提示词中按 `prompt.max_elements`（默认 120）截断，超出时在元素块末尾标注总数。
- 稳定期由变化门控判定：动作后调用 `capture.mark_action`，先保证距首个动作开始至少经过 `settle_quiet_ms`（避免应用尚未重绘就判定「无变化」），再等亮度网格连续 `settle_quiet_ms` 无变化，或到 `settle_max_ms` 上限，再取下一帧；不使用固定 sleep。
- `done` 文本守卫（`DoneGuard.negativeConclusion(in:)`，先于 verify 执行，无论 `loop.verify_before_done` 是否开启都生效）：`done.text` 非空且命中明确表达目标未达成的确定性短语（中文：`未过关` / `没有过关` / `没过关` / `未通过` / `没通过` / `没有通过` / `未通关` / `未完成` / `没完成` / `没有完成` / `任务失败` / `通关失败` / `失败` / `超时` / `未达标` / `目标未达成` / `未达成` / `不满足要求` / `不符合要求` / `没成功` / `未成功` / `没有成功` / `0 分` / `0分` / `零分` / `未得分`；英文大小写不敏感：`not passed` / `did not pass` / `not pass` / `failed` / `failure` / `timeout` / `timed out` / `not completed` / `incomplete` / `unsucceeded` / `unsuccessful` / `game over without` / `not met` / `unmet` / `time limit exceeded` 等；以及仅在全文缺少成功标记时才判负的结算语境与未满分指标：中文 `游戏结束` / `游戏已结束` / `游戏已经结束` / `本局结束` / `本局已结束` / `本局已经结束` / `本回合结束` / `本回合已结束` / `本回合已经结束` / `本轮结束` / `本轮已结束` / `本轮已经结束` / `结算`，英文 `game over` / `game ended`，指标 `正确率 a/b` / `准确率 a/b`（a < b，允许 `为` / `是` / 冒号 / 等号，斜杠可为全角 `／`）与英文 `accuracy a/b`（a < b）——`得分 a/b`（含英文 `score` / `scored a/b`）不在此列：分母是满分或加分上限而非通关门槛，仅凭得分不能否决带完成证据的 `done`（如 `已到达终点，得分 702/1000`、`已过关，得分 702/1000` 不命中）；成功标记为中文 `通关成功` / `挑战成功` / `过关成功` / `成功过关` / `已过关` / `恭喜过关` / `已通关` / `结算成功` / `任务完成` / `任务已完成` / `成功完成`、英文 `level passed` / `level cleared` / `you win` / `victory` / `success`）时按 verify 驳回处理：不结束、不写 `session.status=done`、`emit("done guard: rejected (<命中词>)")`、历史追加 `FAILED: rejected_done`，`notes` 前置 `结论自相矛盾：done 文本显示任务未达成（<命中词>）。若确实未成功请输出 fail "原因"；若还能补救请继续动作，不要输出 done。`，`blockedDones++`（与 verify 驳回共用计数）；达到 `no_progress_limit` 次记录后以 `outcome=failed`、原因 `done rejected N times` 结束，否则记录本步并继续下一步。带否定前缀的正向语义不误伤（如 `全部完成`、`已通过验证`、`没有失败记录`、`已导出成功`、`没有超时`、`未出现超时`、`通关成功`、`No failures recorded`、`Verification passed`），普通任务的 `已结束`、`完成 1/2 项`、`已完成 5/5 项` 不命中；`done.text` 为 nil/空不触发守卫，走原有 verify 流程。
- 指标/结算型 `done` 需明确成功证据（`DoneGuard.requiresSuccessEvidence(in:)`，在 `negativeConclusion` 未命中后检查）：`done.text` 非空、含结算或正确率类关键词（中文 `正确率` / `准确率` / `结算` / `游戏结束` / `游戏已结束` / `游戏已经结束` / `本局结束` / `本局已结束` / `本局已经结束` / `本回合结束` / `本回合已结束` / `本回合已经结束` / `本轮结束` / `本轮已结束` / `本轮已经结束`，英文 `accuracy` / `game over` / `game ended` / `settlement`）且不含成功标记时为 true（如 `正确率 5/5`、`结算画面已显示`）；仅含 `得分 a/b`（含英文 `score` / `scored a/b`）不触发，按普通 `done` 流程处理（`verify_before_done=true` 时照常 verify，关闭时直接通过，`已到达终点，得分 702/1000` 放行）：即使 `loop.verify_before_done=false` 也发一次 verify，跳过时 `emit("done guard: metric done requires explicit verify")`；仅 `ok` 通过，`reject` / `unknown` / 无结论 / 请求异常一律按驳回处理（历史写 `FAILED: verify_failed`、`notes` 前置 `验证驳回：结果指标缺少明确成功证据…`、`blockedDones++`，达到 `no_progress_limit` 次以 `outcome=failed`、原因 `verification rejected done N times` 结束），日志 `verify failed: <reason|no verdict|request failed>`；普通文本 `已打开游戏`、`全部完成`、含成功标记的 `任务完成，得分 300/300` 不触发。
- `done` 不立即信任：未触发文本守卫且（`loop.verify_before_done=true` 或指标/结算型 `done` 需明确成功证据）时始终校验（本会话尚未执行过动作也校验），客户端先 `markAction(now)`、等 `after` 帧（`latest(after: now, waitMs: 800)`，回退当前帧），`before` 取最后一个动作所依据的帧（回退当前帧），`actions` 取本会话动作列表尾部 24 条（为空时写 `(无)`）；发一次非流式 `POST /v1/chat/completions`（`PromptBuilder.verifyRequest`：单条 `user`，`content` 依次为 text、before 图、after 图；`temperature=0`、`max_tokens=prompt.verify_max_tokens`（默认 64）、`enable_thinking=false`、`guided_grammar=ActionsGrammar.verifyEBNF`）。`VerifyParser` 取首个非空行首词（大小写不敏感，去成对引号并反转义）：
  - `ok`：通过，`emit("verify ok")`；
  - `reject`：拦截 `done`，历史追加 `FAILED: verify_failed`，`notes` 前置 `验证驳回：<reason>。请执行未完成的下一步动作，不要再次输出 done；确实无法继续时才输出 fail`（任务文本含 `xlsx`/`excel` 时在中间追加 Numbers 导出提示：`Numbers 表格改动不会自动写回 .xlsx，cmd+s 无效：请 open "终端" 后在终端执行 osascript -e 'tell application "Numbers Creator Studio" to export front document to POSIX file "/完整路径/文件名.xlsx" as Microsoft Excel' 导出覆盖`），`blockedDones++`；达到 `no_progress_limit` 次记录后以 `outcome=failed`、原因 `verification rejected done N times` 结束，否则继续下一步；
  - `unknown` / 空 / 无法解析 / 请求异常（含 429/503/504 重试耗尽）：非指标型 `done` 按「无结论」fail-open，`emit("verify skipped: ...")` 或 `verify error`，`done` 照常生效；指标/结算型 `done` 按上一段 `verify_failed` 驳回；
  - 校验提示词要求结合动作记录与前后两张图逐项核对任务要求；多步骤/跨应用任务中动作记录作为此前步骤的证据，避免只看最后一张图误判；修改或保存本地文件的任务必须能在动作记录中看到保存/导出证据（如 `cmd+s`、导出覆盖目标文件），否则输出 `reject`；任务要求达成某个目标、通过某项测试或通关某个游戏关卡，而截图显示未过关、失败、结算未达标、超时或任务要求的结果明显没有出现时，必须输出 `reject` 并说明未达成项，不得因为操作记录结束或模型自称完成就输出 `ok`，结算画面显示未过关/失败/未达标/超时时即使动作记录看起来完整也输出 `reject`；即使任务文本只要求看到结算或结果画面就停下，只要结算或结果画面显示未过关、失败、未达标，或任务要求达成的结果指标（如正确率）明显未达任务要求，也必须输出 `reject` 并说明未达成项；仅展示得分 a/b（b 为满分或加分上限、任务未要求达到该分值）不能单独判为未完成，画面有任务要求的达成证据时可输出 `ok`；输出 `ok` 必须引用截图或动作记录中的明确完成证据，证据不足时输出 `unknown`。
- 通过校验的 `done` 记一条 `ActionResult(status:"ok", via:"noop")`，`raw`/`actions` 含本步已执行行加 `done` 行，落盘后 `session.status=done`，返回 `outcome=done`，`reason=done.text`。
- `fail` 执行后落盘本步并返回 `outcome=failed`，`reason=fail.text`。
- 流内 `error` chunk 或传输异常：`emit("stream error: ...")`，历史追加 `{a:"", r:"FAILED: stream_error"}`，本步不再用 `temperature=0` 重试；若已执行动作则退避 200 ms，下一步重新观测，已执行动作不重放。
- 等待用户确认期间若收到停止请求（急停或 `Loop.stop`），UI confirmer 立即以拒绝唤醒 `confirm`，随后检查会话 generation 与 `stopping` 状态并返回 `outcome=stopped`，不再执行同一步剩余动作。暂停中收到的剩余动作作废，恢复后从下一步重新观测。壳通过 `loop.onEvent` 渲染时间线与结果。
- 动作生成阶段同一会话只有一个在飞流式请求；`done` 校验请求在生成流结束后才发出。开启 `loop.coordinate_refinement` 时，坐标精修 `complete` 会在动作流尚未结束、逐行执行动作的过程中发出（短请求，每次 4 s 超时取消；`drag` 的起点与终点两次请求并行），可能与生成流尾部短暂重叠，同一时刻最多有 2 个并行精修请求；`transport.cancel()` 仍取消当前生成流。停止/急停时 `transport.cancel()` 关闭连接，网关会 abort 上游生成；精修请求返回后若会话已停止或切换代次，`handleLine` 直接返回 `stopped`，不执行动作。
- 无变化反馈：本步执行过会改变屏幕的动作（`click` / `double` / `right` / `drag` / `scroll` / `type` / `select` / `append` / `press` / `open`）且最后一个动作结果为 `ok` 时，稳定期结束后用 `capture.changed(since: 首个改屏动作开始时刻)` 判定（`say` 等不改屏动作不设置该时间戳，避免同一步里先 `say` 再 `open` 时拿 `say` 的时间戳判 `open` 的画面变化而误报 `NO EFFECT`）；纯 `scroll` 步且动作前元素表非空时改用前后元素表的视口签名（角色 + 标签 + 值 + 取整中心点）是否变化来判定，避免轮播、计时器等动态像素把原地滚动误判为有变化。本步只包含对文本输入类或表格单元格（`textfield` / `textarea` / `searchfield` / `combobox` / `cell`，即 `ElementRole.focusRoles`）的 `click` / `double` / `focus` 时跳过该判定（聚焦空输入框通常不产生像素变化，避免误导模型反复点击输入框）。没有变化就给本步最后一条历史追加 `NO EFFECT: screen did not change`，让模型下一步换做法。同一意图（动词 + 元素角色与标签 + 按键 + 文本，忽略每帧变化的元素编号；坐标寻址动作保留坐标，`drag` 保留起点、中间点与终点组成的完整点序列；`scroll` 只取 `dy` 数值、忽略目标元素与坐标；`wait` / `say` / `point` / `move` / `focus` 等不改屏动作不进入意图签名）连续 `no_progress_limit` 步都没有引起变化时，`outcome=no_progress` 提前结束。该判定是启发式的：用户移动鼠标、光标闪烁或时钟控件也会算作变化，只用于提示与早停，不作为动作成功与否的凭据。
- `check_no_progress`：三条独立判定，任一命中即 `no_progress` 终止（`session.status = failed`）。
  - 静默步：连续 `no_progress_limit`（默认 3）步模型没有给出任何有效动作行（只回空、非法行，或只有 `say`）。判定依据是「有没有 `say` 之外的有效动作行」，与帧是否变化无关。
  - 重复步：只看动作意图，不看帧 `hash`，也不看元素编号；坐标寻址动作保留坐标、`drag` 保留完整点序列。`wait` / `say` / `point` / `move` / `focus` 等不改屏动作不进入意图签名，也不重置重复/交替/无效步计数，因此 `[drag, wait]`、`wait`、`[drag, wait]` 这类序列仍把相同的 `drag` 计为连续重复；仅 `say` 的步骤计入静默步，仅 `wait` / `point` / `move` / `focus` 的步骤计为中性空转步（达 `no_progress_limit` 步前置提示，达 `2 × no_progress_limit` 步按 `no_progress` / `repeated actions` 终止），等待不算进展。连续 `no_progress_limit` 步意图序列完全相同（例如 `type` 打向同一角色的同一标签字段，编号每帧变化也算同一意图）时，前置提示明确「禁止原样重发，必须改变做法、改变坐标或先用 `press z` 撤销后重试」；从第 `no_progress_limit + 1` 次起至 `2 × no_progress_limit` 前，重复意图序列里的动作被拒绝执行：该动作不注入，`history` 记 `BLOCKED: duplicate action ...`（不记 `ok`），并前置拒绝提示、结束本步迫使模型下一步换动作；连续 `2 × no_progress_limit` 步仍重复则 `no_progress` 终止。无效果的动作序列连续 `no_progress_limit` 步无进展仍按无效步终止（优先于重复拒绝）。对 `press z` 撤销、方向键等合法重复输入有界放行：前 `no_progress_limit` 次执行并在达到阈值时提示，超过后拒绝执行。两步交替重复（意图按 `A → B → A → B …` 循环达到 `no_progress_limit` 次）时前置提示停止反复点击/检查已完成界面（若任务操作已完成则直接保存、导出或 `done`，否则换一种做法），超过阈值后同样拒绝执行并记 `BLOCKED: duplicate action ...`，达到 `2 × no_progress_limit` 次循环按 `no_progress` 终止；`click → type → press enter` 这类互不相同的多步序列不会触发交替判定。
  - 无效步：会改变屏幕的动作连续 `no_progress_limit` 步都没有带来任何画面变化，见上一条。

## 7. 动作 DSL（权威定义）

### 7.1 动词表

| 动词 | 参数 | 语义 | 幂等 | 默认确认 |
|---|---|---|---|---|
| `click` | `#id` 或 `x y`，可选 `left/right/middle`、`count` | 单击；元素目标先走 AXPress（文本输入类控件除外，直接真实点击以置入光标），失败回退元素中心点击 | 否 | 否 |
| `double` | 同上 | 双击 | 否 | 否 |
| `right` | 同上 | 右键单击 | 否 | 否 |
| `move` | `#id` 或 `x y` | 移动光标 | 是 | 否 |
| `drag` | `x1 y1 x2 y2 [x3 y3 ...]` | 拖拽；2–32 个点（偶数个坐标），多余点作为中间点 `via`，按住鼠标依次经过起点→中间点→终点，每段按截图距离 ≤ 10 px 细分插值（段间约 12 ms），整条路径只发一次 `mouseDown`/`mouseUp` | 否 | 是 |
| `scroll` | `#id`/`x y`，`dy` | 滚动；`dy` 为像素滚动量，按 40 px/行换算为滚轮行数（非零至少 1 行），`dy>0` 向下（查看更下方内容），`dy<0` 向上；元素中心位于截图顶部 140 px 内（浏览器标签/地址栏/书签栏等外壳）时改用截图中心作为滚动点 | 是 | 否 |
| `type` | `"text"` 或 `#id "text"` | 输入文本：单行文本控件（`textfield` / `searchfield` / `combobox`）整体替换其值，其它文本目标替换选中内容；`AXPlaceholderValue` 与 `AXValue` 相同或 `AXValue` 以其开头时先剥掉占位文本再写；写 AX 值后读回校验，失败回退键盘事件 | 否 | 视内容 |
| `select` | `#id "option"` | 在元素的下拉/列表选项中选择 label 匹配项；精确优先、包含次之，失败返回可选 label；`combobox` 写值后再真实点击并按 Return 提交 | 否 | 否 |
| `append` | `"text"` 或 `#id "text"` | 追加文本：聚焦后 `Cmd+Down` 到末尾再输入，保留原内容 | 否 | 视内容 |
| `focus` | `#id` | 聚焦元素，不点击、不输入 | 是 | 否 |
| `press` | 键组合 | 按键 | 否 | 视按键 |
| `open` | 应用名、文件夹名或路径 | 打开应用或文件夹，不产生输入事件；单段名称先匹配已知文件夹，再在 home / Desktop / Documents / Downloads 下查找同名目录；应用名依次匹配 `/Applications`、`/Applications/Utilities`、`/System/Applications`、`/System/Applications/Utilities`、`~/Applications` 下的 `.app`、内置本地化系统应用别名（`终端`/`Terminal`、`文本编辑`、`预览`、`计算器`、`备忘录`）和正在运行应用的本地化名称；需要激活时等待目标应用成为前台后才返回；不接受 URL 与 shell 片段 | 是 | 未知应用或目录时 |
| `wait` | `ms` | 等待 | 是 | 否 |
| `point` | `#id` 或 `x y` | 仅高亮，不动作 | 是 | 否 |
| `say` | `"text"` | 过程反馈，展示给用户 | 是 | 否 |
| `done` | `"summary"` | 终止并报告 | 是 | 否 |
| `fail` | `"reason"` | 放弃并报告 | 是 | 否 |

### 7.2 文法

`guided_grammar` 随每个动作生成请求发送，定义为 `ActionsGrammar.ebnf`（`client/Sources/GammaSkydiveCore/ActionsGrammar.swift`），覆盖全部 17 个动词：

```ebnf
root ::= line ("\n" line)*
line ::= click | double | right_click | move | drag | scroll | type | select | append | focus | press | open | wait | point | say | done | fail

target ::= "#" [0-9]+ | [0-9]+ " " [0-9]+
xy ::= [0-9]+ " " [0-9]+
button ::= "left" | "right" | "middle"
button_opt ::= " " button | ""
count ::= "1" | "2" | "3"
count_opt ::= " " count | ""

click ::= "click " target button_opt count_opt
double ::= "double " target
right_click ::= "right " target
move ::= "move " target
drag ::= "drag " xy (" " xy)+
scroll ::= "scroll " target " dy " "-"? [0-9]+ | "scroll " target " " "-"? [0-9]+
type ::= "type " string | "type #" [0-9]+ " " string
select ::= "select #" [0-9]+ " " string
append ::= "append " string | "append #" [0-9]+ " " string
focus ::= "focus #" [0-9]+
press ::= "press " chord
open ::= "open " string
wait ::= "wait " [0-9]+
point ::= "point " target (" " string)?
say ::= "say " string
done ::= "done " string
fail ::= "fail " string

chord ::= key ("+" key)*
key ::= "cmd" | "command" | "ctrl" | "control" | "alt" | "option" | "shift" | "return" | "enter" | "tab" | "escape" | "esc" | "space" | "up" | "down" | "left" | "right" | "backspace" | "delete" | "home" | "end" | "pageup" | "pagedown" | "f1" | ... | "f12" | [a-z0-9] | "-" | "=" | "[" | "]" | ";" | "," | "." | "/"

string ::= "\"" char* "\""
char ::= [^"\\\n] | "\\" ["\\" "n" "t"]
```

`done` 校验使用独立文法 `ActionsGrammar.verifyEBNF`：

```ebnf
root ::= verdict " " string
verdict ::= "ok" | "reject" | "unknown"
string ::= "\"" char* "\""
char ::= [^"\\\n] | "\\" ["\\" "n" "t"]
```

约束：

- 一行动作，行内不出现注释、不出现第二个动词
- 字符串用双引号，内部转义 `\"` `\\` `\n` `\t`，不允许裸换行
- 数值一律十进制整数
- `click` 的 `count` 只允许 1/2/3；`double` 只接受 `target`；`select` 只接受 `#N` 元素目标；`append` 文本非空；`type` / `append` 支持无目标形态
- `scroll` 同时接受 `scroll #N dy -3` 与 `scroll #N -3`
- `drag` 至少 4 个整数点坐标且总点数为 2–32（坐标个数为偶数），超过 32 点被拒绝；中间点与起点/终点同样参与越界校验，越界返回 `point_out_of_bounds`
- `press` 键名小写，用 `+` 连接；`enter` 与 `return` 等价，`esc` 与 `escape` 等价，`delete` 与 `backspace` 等价；可用键集合与 `LineParser` 校验表一致
- 文法只约束输出形状；`caps`、元素编号存在性、坐标越界由客户端生成后校验，失败记 `parse_error` 或 `FAILED: <原因>`
- `open`、`wait`、`press return`、`press escape`、`done`、`fail` 执行后结束本步，剩余动作不执行

### 7.3 坐标约定

- 模型只看到**截图坐标**（即上行 JPEG 的像素坐标），或元素编号
- 客户端换算到物理像素，再换算到全局坐标：

```
gx = frame.display.x + (shot_x + 0.5) * frame.display.width_pt  / frame.width
gy = frame.display.y + (shot_y + 0.5) * frame.display.height_pt / frame.height
```

- 元素编号优先；元素命令在**执行时刻**重读该元素并用其当前中心点，不使用表里缓存的位置
- 编号失效（元素消失或快照变化）时返回 `stale_target`，由模型在下一步用新表重试；不按记忆坐标回退
- 坐标命令同样绑定帧：帧龄期超过 `gate.stale_ms`，且其后有变化区域落在目标点 48 px 内时返回 `stale_target`；无变化的心跳帧不算
- 越界坐标视为无效动作，不截断、不猜测

### 7.4 元素编号格式（提示词元素表）

```
#1 button "保存" @868,78
#2 textfield "搜索" (focused) @222,136
#3 button "提交" (disabled) @640,700
```

只发中心点与名称/值，不发宽高；名称与值各截断到 60 字符（终端前台窗口 `textarea` 的 `value` 保留末尾最多 4000 字符，见 §4.2）。`secure=true` 的输入框只上报存在，不上报值，其子树不读取。装饰标记的顺序固定为 `(disabled)`、`(focused)`，均位于 `@x,y` 之前；`(focused)` 表示该控件当前持有输入焦点（直接 `type` 即可输入）。文本类元素的值由 `ElementRole.displayValue` 剥掉 `AXPlaceholderValue` 占位文本后显示，`type #N` 写值前使用同一函数，保证看到的与写入的一致。

元素表原始上限 `ax.max_elements`（120），按「焦点窗口优先、面积降序」截断；写入提示词时 `PromptBuilder` 再按 `prompt.max_elements`（默认 120）截断，超出时末行标注「共 N 个元素，仅列出前 M 个」。表内编号按窗口、行、列阅读顺序分配（见 §4.2）；应用菜单栏顶层项（`menubaritem`）与已展开菜单项（`menuitem`）列在所有窗口元素之后。该文本块与当前帧一一对应，编号只在当前截图内有效，客户端不跨帧复用编号。

## 8. 安全门

### 8.1 决策

| 类别 | 规则 | 结果 |
|---|---|---|
| 动词不在 `caps` | — | Deny |
| 坐标越界 / 元素不存在 | — | Deny |
| 文本含 shell 危险片段 | `rm -rf`、`curl … | sh`、`sudo`、重定向到系统路径等 | Deny |
| 目标是安全输入框 | `Element.secure` 或窗口为密码管理器 | Deny |
| 敏感动作 | 发送、删除、支付、输入凭据、安装、授权 | Confirm |
| 未知应用 | 不在应用白名单，也不在运行中列表 | Confirm |
| 拖拽 | — | Confirm |
| 单步动作数 > 3 | 批量执行上限 | Confirm |
| 点击速率 > 4 次/秒 | — | 拒绝并降速 |

上表「默认确认」的规则可用 `gate.confirm` 按名字覆盖，规则名：`drag`（拖拽）、`batch`（单步动作数超限）、`unknown_app`（未知应用）、`sensitive_text`（敏感文本）。`caps`、越界、`secure`、危险文本四类不可覆盖。

悬浮壳以 `--full-access` 启动时，`Confirm` 决策在 confirmer 处直接返回允许（不弹确认卡片），`Deny` 规则（`caps`、越界、`secure`、危险文本、`click_rate`）仍然拒绝；该模式只由启动参数开启，不写入配置。

### 8.2 暂停与急停

- 用户按键、点击、滚轮或明显移动鼠标 → 中断当前步骤并 `pause("user_input")`，UI 提示"代理已暂停"
- 暂停中本步已收到的剩余动作作废：恢复后不接着执行旧动作，下一步重新观测
- 恢复：暂停满 1 s 后再按一次 Esc → `resume()`；1 s 内连按两次 Esc 仍是停止（`kill_all`），不会误恢复
- 连按两次 Esc / 点击停止按钮 → 立即取消当前流（关闭连接，网关 abort 上游）、释放输入锁
- 屏幕锁定、用户切换账户 → `pause("screen_locked")`
- 前台切换到排除列表中的应用 → `pause("sensitive_app")`
- 悬浮壳：执行中过程面板点击穿透（`ignoresMouseEvents = true`）且不抢焦点；仅在 `.waitingConfirm` 时同一面板区域显示确认卡片并临时接收点击/成为 key 窗口，确认后恢复穿透并恢复之前的前台应用。等确认期间 `agentBusy=false`（只有 `session.status == .running` 才为真），面板内点击被 tap 忽略，Esc 仍可走双击急停；`⌥.` 等价于手动暂停/恢复

### 8.3 输入锁

- 同一时刻只能有一个会话持有输入锁
- 锁的获取在会话开始，释放在终止/暂停/崩溃恢复
- 用户输入优先级永远高于代理，执行器在注入前检查最近 200 ms 内是否有真实输入

### 8.4 输入注入

- 规划与注入分离：`input.plan` 把动作翻译成 `[OSEvent]` 纯值数组，`input.post` 是唯一接触系统的位置
- 首版只有两种注入模式：`dry_run`（只记录事件，不投递）与 `drive`（投递到系统 HID 流，真实光标移动）；进程级注入 `background` 留到后续版本，`PostTarget`（`system` / `process(pid)`）保留该取值
- 每个事件写入 magic tag（`eventSourceUserData`），事件 tap 据此忽略 agent 自己的输入
- 事件源用私有状态，`localEventsSuppressionInterval=0`，避免用户输入后 250 ms 内的合成事件被系统压制
- 文本走 unicode 事件，与键盘布局无关，每个字符单独投递一对 keyDown/keyUp（多字符放在同一个 `CGEvent` 里只会被 AppKit 消费首字符）；快捷键走物理键码；拖拽必须插值（对相邻点按截图距离 ≤ 10 px 细分，段间约 12 ms，单次 `drag` 全程只按下/抬起一次），否则应用识别不到拖动
- 按住状态只记录**真正投递成功**的事件；注入失败、用户中断、会话停止三处都必须 `input.release_all()`，先释放鼠标键，再按按下顺序逆序释放按键
- 元素命令顺序：重读快照校验 → `click` 对非文本输入类元素尝试 `AXPress`，文本输入类（`textfield` / `textarea` / `searchfield` / `combobox`）与表格单元格（`cell`，即 `ElementRole.focusRoles`）跳过 `AXPress` 直接真实点击元素中心以置入光标或选中单元格（Numbers 的单元格 `AXPress` 返回成功但不会选中，导致后续 `type` 落空）；`focus` 先试 `AXFocused`，失败回退真实点击；其它情况回退到元素当前中心的真实点击
- `type #N` 顺序：单行文本控件直接写 `AXValue` 为给定文本；其它文本目标写 `AXSelectedText` → 写 `AXValue` → 在 `input.ax_type_settle_ms` 内轮询读回确认，确认失败才回退键盘事件。写入前用 `AXPlaceholderValue`（缺失时为空）剥掉 `AXValue` 开头的占位文本副本（含零宽字符），避免飞书等 Web 编辑器把占位文案当成真实内容写进输入框。单行控件不依赖选区，避免应用只预选部分文本时残留旧内容；AX 写值失败时先 `cmd+a` 选中旧值再走键盘输入，避免追加
- `select #N "option"`：先尝试写 `AXValue` 并读回；`combobox` 读回匹配后还要真实点击控件中心并按 Return 提交，返回 `ax-select+commit`，因为 TextEdit 的「字体大小」这类控件接受 AX 值但不把格式应用到文档；否则在子项里按 label 精确匹配、再按包含匹配并 `AXPress`；下拉未展开时先 `AXPress` 展开、等 150 ms 再读。找不到时返回 `select_not_found: <前 8 个可选 label>`，不按坐标盲点；展开后失败会尽力用 `AXCancel` 收起菜单
- `append`：聚焦元素后由事件规划先发 `Cmd+Down` 到文本末尾，再走 unicode 输入，保留原内容；聚焦失败返回 `append_failed: focus`。该路径依赖 App 对 `Cmd+Down` 的解释，失败按普通执行错误回传
- 点击节奏：`input.click_hover_ms` 在移到目标后、按下前插入等待；`input.click_hold_ms` 在按下与抬起之间插入等待。默认 0，用于悬停才展开的菜单或需要按住时长的控件
- `open` 不产生输入事件：应用走 `NSWorkspace.openApplication`，文件夹固定用 Finder 打开，5 s 超时返回 `open_timeout`。文件夹参数按 `POSIX 路径 → 已知文件夹名 → home/Desktop/Documents/Downloads 下的同名目录 → 内置本地化系统应用别名 → 应用目录中的 `.app` → 运行中应用本地化名称` 顺序解析，单段名称可直达用户目录树里的文件夹；系统应用未运行（如刚关闭 Terminal 窗口）时仍能解析 `open "终端"`。需要激活时，打开回调拿到 `NSRunningApplication` 后调用 `activate(options: [.activateAllWindows])`，轮询 `NSWorkspace.frontmostApplication` 直到目标 PID 成为前台（最多 1.5 s，再等 200 ms）才返回，避免 `open "终端"` 返回后下一帧仍显示旧应用

### 8.5 用户优先的实现

- 事件 tap 以 `listenOnly` 安装，只观察，永不修改或拦截事件；安装失败时降级为「只能手动暂停」
- agent 自己发出的事件通过 magic tag 识别并忽略，不会自我中断
- 双 Esc（1 s 内）→ `killAll`：取消当前 SSE、清空执行队列、释放按住状态
- 有命令在飞时，用户的任意按键、点击、滚轮、拖拽 → `interrupt`：中断当前流，已排队的命令作废
- 裸鼠标移动需 0.25 s 内累计 3 次才判定为接管，避免触控板误触停掉任务；三档容差 `sensitive` / `standard` / `assistive` 可配
- 中断在协议上没有 NACK 信道：客户端 abort 请求，服务端取消上游生成；下一步用 `history` 中的 `{"a":"","r":"interrupted by user"}` 告知模型
- 悬浮壳以 `.nonactivatingPanel` + `NSApp.setActivationPolicy(.accessory)` 运行，不成为前台应用、不抢键盘焦点；提交后 `resignKey` 并恢复提交前的前台应用。壳面板为 key 窗口时，通过 `input_tap.should_ignore` 忽略面板内输入（运行态 Esc keyDown 除外），并忽略 `⌥Space` / `⌥.` 控制热键；空闲/完成态在输入框按 Esc 只收起面板，不进入会话急停

## 9. 脱敏

- 默认策略：全屏采集，排除列表（`redact.apps`）内应用整窗打码；打码在采集管线内完成，直接体现在 JPEG 里，不走单独的上行字段
- 密码框通过 `Element.secure` 识别；提取阶段直接跳过它的子树，不读标签、不读值，只上报「此处存在一个安全输入框」
- 可选区域遮罩（用户框选矩形）属后续项；首版只有整窗打码
- 打码发生在编码之前；编码为 JPEG q70，日志里只保存打码后的图，原始帧不落盘
- 打码矩形由 `CGWindowListCopyWindowInfo` 的窗口边界换算得到，因此只覆盖屏幕上的窗口区域；同一应用的最小化/离屏窗口无需处理
- 壳自身窗口不通过打码处理，而是在 `SCContentFilter(display:excludingWindows:)` 中直接排除，且面板 `sharingType = .none`，不会进入采集帧、日志帧或窗口共享
- 服务端不得要求原始图；客户端拒绝关闭脱敏的请求

## 10. 配置

| 键 | 默认 | 说明 |
|---|---|---|
| `capture.max_fps` | 4 | 采集上限，变化门控在此之后 |
| `capture.change_threshold` | 6 | 256×160 亮度网格的单点差值阈值（0–255） |
| `capture.heartbeat_s` | 1 | 无变化时补发心跳帧的间隔 |
| `capture.ring_size` | 64 | 帧环形缓冲容量，供 stale 判定与前后帧对比 |
| `capture.max_edge` | 1280 | 编码图长边上限，采集时直接降采样 |
| `capture.settle_quiet_ms` | 250 | 动作后判定「界面已静默」所需的连续无变化时长 |
| `capture.settle_max_ms` | 1500 | 稳定期上限，超时也进入下一步 |
| `image.format` | `jpeg` | 编码格式 |
| `image.quality` | 70 | JPEG 质量 |
| `ax.max_elements` | 120 | 元素表上限（写入提示词前再由 `prompt.max_elements` 截断） |
| `ax.max_nodes` | 4000 | 单次树遍历节点上限 |
| `ax.budget_ms` | 800 | 提取超时即降级为纯像素 |
| `ax.include_offscreen` | false | — |
| `ax.no_controls_ttl_ms` | 5000 | 窗口在预算内没有可用控件时，跳过 AX 遍历的时长（0–60000）；`0` 关闭缓存 |
| `input.mode` | `dry_run` | `dry_run` / `drive`，首次启动必须是 `dry_run` |
| `input.ax_first` | true | 元素命令优先走辅助功能动作 |
| `input.ax_type_settle_ms` | 200 | AX 写值后的读回确认窗口 |
| `input.click_hover_ms` | 0 | 鼠标移到目标后、按下前的等待（0–1000） |
| `input.click_hold_ms` | 0 | 鼠标按下到抬起之间的等待（0–1000） |
| `gate.stale_ms` | 1500 | 坐标动作对应的帧超过此龄期且屏幕有变化即拒绝 |
| `gate.pointer_tolerance` | `standard` | `sensitive` / `standard` / `assistive` |
| `redact.apps` | `[]` | 排除应用的 bundle id |
| `transport.endpoint` | `local` | 模型端点：`local`（私有化网关）或 `cloud`（OpenAI 兼容云端点） |
| `transport.base_url` | `http://10.10.10.1:8080` | 仅 `endpoint=local` 使用；MacBook 直连 Spark 的网关地址 |
| `transport.cloud.base_url` | `https://token-plan.maas.qianwenaiapi.com/compatible-mode/v1` | 仅 `endpoint=cloud` 使用；合法 http(s) URL，已含 `/v1`，客户端自动去除末尾斜杠后拼接 `/chat/completions` |
| `transport.cloud.model` | `qwen4-35b-a3b` | 仅 `endpoint=cloud` 使用；非空，写入请求体 `model` 字段 |
| `transport.connect_ms` | 2000 | 建连超时；当前未接入 `URLSession` 配置 |
| `transport.first_byte_ms` | 8000 | 单次请求等待上限（`timeoutIntervalForRequest`，与 `timeout_ms` 取较小值） |
| `transport.timeout_ms` | 30000 | 资源总超时；`done` 校验请求复用此值 |
| `transport.retries` | 3 | 429/503 指数退避重试上限（初始 0.5 s，0–10）；504 固定降 `max_tokens` 重试一次；流已输出 content 后不重试 |
| `prompt.temperature` | 0.1 | 动作生成温度（0–2）；空回复重试用 0 |
| `prompt.top_p` | 0.9 | 动作生成 top_p（0–1） |
| `prompt.max_tokens` | 512 | 动作生成输出上限（1–8192）；`prompt.thinking=true` 时建议调大，避免思考过程耗尽配额导致 `content` 为空 |
| `prompt.max_elements` | 120 | 写入提示词的元素行上限（1–120）；超出时末行标注总数 |
| `prompt.history_limit` | 8 | 写入提示词的历史条数上限（1–8），取最近 N 条 |
| `prompt.verify_max_tokens` | 64 | `done` 校验输出上限（1–512） |
| `prompt.coordinate_grid` | false | 动作生成截图叠加淡色坐标网格（按 `coordinate_grid_interval` 画细线 + 上/左边缘像素刻度），宽高与坐标系不变；默认关闭时截图字节不变 |
| `prompt.coordinate_grid_interval` | 100 | 坐标网格间隔 px（20–200）；网格线与刻度标签均使用该间隔 |
| `prompt.thinking` | false | 开启时动作生成请求发送 `chat_template_kwargs.enable_thinking=true`；默认关闭；`done` 校验请求恒为 `false` |
| `loop.max_steps` | 40 | — |
| `loop.max_actions_per_step` | 3 | 客户端本地截断本步执行动作数，不再随请求发送 |
| `loop.no_progress_limit` | 3 | — |
| `loop.verify_before_done` | true | `done` 前由客户端发非流式校验请求 |
| `loop.drift_compensation` | false | 坐标动作执行前用最新帧与模型帧做灰度平移匹配并修正坐标；默认关闭零开销 |
| `loop.drift_compensation_max_px` | 400 | 漂移补偿单轴最大位移（0–1600 px），超过上限或位移低于 6 px 时放弃补偿 |
| `loop.coordinate_refinement` | false | 像素坐标动作（`click` / `double` / `right` / `move` 的 `x y` 形式，以及 `drag` 的起点与终点；多点 `drag` 中间点 `via` 不精修）执行前裁剪局部放大图交给模型二次确认并修正坐标；`drag` 两端并行各发 1 次请求；默认关闭零开销、不额外发请求 |
| `loop.coordinate_refinement_radius` | 240 | 坐标精修裁剪半窗 px（100–600）；裁剪窗口 `2×radius` 并 clamp 到帧内，放大最多 3 倍且长边 ≤ 1600 px |
| `gate.confirm` | `{}` | 按规则名覆盖确认：键为 `drag` / `batch` / `unknown_app` / `sensitive_text`，值为 `false` 表示该规则不再确认 |
| `gate.max_clicks_per_sec` | 4 | — |
| `log.dir` | `~/.gamma-skydive/sessions` | — |
| `log.retain_days` | 7 | — |

配置加载时做 schema 校验，未知键报错而非忽略（含 `transport.cloud` 内未知键）；`transport.endpoint` 只能是 `local` / `cloud`，`transport.cloud.base_url` 必须是合法 http(s) URL，`transport.cloud.model` 非空。未配置任何新键时默认 `endpoint=local`，行为与旧配置一致。

认证凭据不进配置文件：local 端点从环境变量 `GAMMA_SKYDIVE_TOKEN` 读取，非空时作为 `Authorization: Bearer <token>` 发送，为空则不带该头；cloud 端点只从环境变量 `GAMMA_SKYDIVE_CLOUD_API_KEY` 读取，作为 `Authorization: Bearer <key>` 发送，`endpoint=cloud` 且该变量空/缺失时在建立模型客户端前报错并以非零退出码结束（不回退 local），`config check` 不打印 key 明文，`doctor` 只显示 api key 已配置/缺失。

悬浮壳没有新增配置键：启动的初始模式取 `input.mode`，`--mode` 可覆盖，面板内按钮按会话切换；`--full-access` 也只作为启动参数，不落配置；面板位置不属于配置，存在 `UserDefaults`（`gamma.skydive.shell.x` / `gamma.skydive.shell.top`）。

## 11. 错误与恢复

动作结果的 `error` 取值固定为下表，新增取值须同步本节与 §4.5：

| 错误码 | 触发 | 处理 |
|---|---|---|
| `stale_target` | 动作绑定的帧已过期，或元素快照变化/消失，或引用当前元素表中不存在的编号 | 不注入，本步剩余动作作废；引用不存在编号时 `notes` 前置纠偏提示 |
| `element_disabled` | 元素 `enabled=false` | 不注入，回传模型 |
| `off_target_window` | 点击点被其他应用窗口遮挡 | 不注入；遮挡应用名只进本地日志 |
| `no_frame_mapping` | 动作对应的帧已不在环形缓冲 | 不注入，重新观测 |
| `open_not_found` | 应用或文件夹无法解析 | 不注入，回传模型 |
| `open_timeout` | `NSWorkspace` 回调超过 5 s | 不注入，回传模型 |
| `select_not_found` | 元素上找不到匹配的选项 label | 不注入，回传可选 label |
| `append_failed` | 目标元素无法聚焦，无法追加文本 | 不注入，回传模型 |
| `type_failed` | AX 写值与键盘事件回退都失败 | 不注入，回传模型 |
| `bad_command` | 动作缺少必要参数，或动词与执行路径不匹配 | 不注入，回传模型 |
| `interrupted` | 用户输入中断 | 已注入的动作照常回执 |
| `denied` | 安全门拒绝 | 不注入，回传模型 |

| 场景 | 处理 |
|---|---|
| 采集失败 | 记 `no_frame`，退避 200 ms 重试，连续 5 次暂停并提示权限 |
| 辅助功能树不可用 | 回退纯像素模式，`elements=[]`，继续运行 |
| 上传失败 / 429 / 503 | `ModelClient` 按 `transport.retries` 指数退避重试（初始 0.5 s）；耗尽后记 `stream_error` 并进入下一步，已执行动作不重放 |
| 流中断 | 保留已完整行，未完成行丢弃；记 `stream_error`（历史追加 `FAILED: stream_error`），若 `executed_any=true` 则退避 200 ms 并重新观测；流已输出 content 后不重试 |
| stream 内 error chunk | 抛 `InferenceError.stream`，按流中断处理（同上） |
| `done` 文本自相矛盾（`DoneGuard` 命中：否定结论、结算语境词或 a<b 的正确率/准确率指标，且缺少成功标记） | 拦下 `done`，历史记 `FAILED: rejected_done`，`notes` 前置 `结论自相矛盾：done 文本显示任务未达成（<命中词>）…`，跳过 verify；`blockedDones` 与 verify 驳回共用计数，连续 `no_progress_limit` 次以 `failed` 结束（原因 `done rejected N times`） |
| 正确率/结算语境型 `done` 缺少成功标记（`DoneGuard.requiresSuccessEvidence` 命中；仅含 `得分 a/b` 不触发） | 即使 `loop.verify_before_done=false` 也发 verify；仅 `ok` 通过，`reject` / `unknown` / 无结论 / 请求异常均拦下 `done`，历史记 `FAILED: verify_failed`，`notes` 前置 `验证驳回：结果指标缺少明确成功证据…`，计入 `blockedDones`；连续 `no_progress_limit` 次以 `failed` 结束（原因 `verification rejected done N times`） |
| `done` 校验返回 `reject` | 拦下 `done`，历史记 `FAILED: verify_failed`，`notes` 前置 `验证驳回：<reason>`，继续下一步；连续 `no_progress_limit` 次以 `failed` 结束 |
| `done` 校验返回 `ok` / `unknown` / 空 / 无法解析 / 请求异常（非指标型 `done`） | 仅 `ok` 直接通过；其余按无结论 fail-open，`done` 照常生效，日志记 `verify skipped` / `verify error` |
| 空回复或只有非法行 | 用 `temperature=0` 重试一次；仍无有效动作行计入静默步；本步只有 `say` 而无其他动作也计入静默步 |
| 坐标精修超时 / 请求失败 / 解析失败 | 静默回退原坐标继续执行，`emit("coordinate_refinement: skip timeout|request_failed|decode_failed|unparsable")`（`drag` 带 `drag start` / `drag end` 标签，两端独立回退），不阻塞主流程 |
| 动作执行失败 | 结果回传，让模型下一步自行修正；连续 3 次同类失败升级确认 |
| 无进展 | 连续 3 步没有 `say` 之外的有效动作行（含只有 `say`）→ 每步前置「下一步必须输出界面动作」提示，连续 3 步终止；动作序列重复（达 `no_progress_limit` 提示禁止原样重发，超过阈值拒绝执行并记 `BLOCKED: duplicate action ...`，`2×` 终止）、两步交替重复（同档提示/拒绝/终止）、仅 `wait` / `point` / `move` / `focus` 等不改屏动作（达 `no_progress_limit` 提示，`2×` 终止）或会改变屏幕的动作连续 3 步没有引起画面变化 → 写提示 / `no_progress` 终止 |
| 进程崩溃 | `recorder` 为追加式，启动时检测未完成会话并提供续跑或丢弃 |
| 会话重复 | `action_id` 去重表 TTL 10 分钟，重复动作标记 `skipped` |

## 12. 日志与回放

- 每次会话一个目录：`sessions/<id>/steps.jsonl` + `frames/<frame_id>.jpg` + `frames/<frame_id>.elements.txt`
- 每个 `frame_id` 旁存一份该帧元素表原文（`elements.txt`，未按 `prompt.max_elements` 截断），用于复盘与构造 bench fixture；它与 `steps.jsonl` 里的 `frame.id` 一一对应
- 每步记录「帧 → 元素表摘要 → 动作 → 结果」四元组：帧 `seq` 与 `hash`、元素表 `table_id` 与条目数、动作原文、`ActionResult`（含 `via`）；另记实际 `ChatRequest` 的 `prompt_digest`、`model`、`usage` 与 `timing`
- `frames/<frame_id>.elements.txt` 保存该帧元素表全文（未按 `prompt.max_elements` 截断）
- 只保留打码后的帧；敏感动作仅记录动词与目标，不记录文本内容
- `replay <session>` 按步打印：动作、执行路径、结果、耗时、帧指纹，支持单步重放到当前桌面（仅 `point` 与 `move`，不注入点击）
- 日志字段变更视为架构性变更，须同步更新本文档 §4.6 与 `AGENTS.md` 映射表

## 13. 测试与验收

| 层级 | 内容 |
|---|---|
| 单元 | DSL 解析与拒绝、坐标换算、脱敏、安全门规则表逐条、`input.plan` 事件展开（click / drag / scroll / type / select / append / 组合键）、步骤边界与无变化判定、`release_all` 顺序 |
| 基准 | stepbench：冻结截图 + 元素表，判定首动作正确率与首动作 p50/p90；arenabench：完整任务跑真实循环，判定 outcome；manifest、评分与结论见 `docs/bench.md` |
| 契约 | 假 transport：脚本化 `CompletionEvent`（content/finish/usage/error/done）、`complete` 返回或抛错、`cancel`；`finish_reason=length` 丢尾行、空回复 temp 0 重试、`done` 校验请求结构与 `ok`/`reject`/`unknown`/异常、`say` 写笔记、SSE chunk 映射、429/503/504 重试属性；元素表 stale 与 `executed_any` 语义 |
| 端到端 | 虚拟机内 20–30 个真实任务，覆盖浏览器、表格、文件管理 |
| 验收 | 任务成功率 ≥ 目标值；p95 单步 ≤ 2 s；输入锁零泄漏；急停 ≤ 100 ms 生效；`dry_run` 零注入 |

失败分类固定为四类，便于定位：定位错、理解错、执行错、验证错。

自检：`cd client && swift run self-check` 跑纯逻辑检查（坐标换算、变化门控、元素表与 stale、DSL、动作文法与校验、提示词组装、截图坐标网格、坐标精修、`done` 文本守卫、漂移补偿、事件日志读取与观察注入、流式行缓冲、SSE 与 chunk 映射、配置与端点解析、基准评分、主循环），全绿时退出码 0；2027-01-01 为 1307 项通过。Command Line Tools 不带 XCTest，因此检查以普通可执行目标实现；迁移到 Xcode 后可平移为 XCTest。

### 13.1 与服务端联调结论（2026-12-17）

> 本节是旧 `/v1/step` 编排服务的联调历史记录；服务端已于 2026-12-18 移除 `/v1/step`、`/v1/plan`、`/v1/verify`，现行契约见 §13.2 与 `docs/server-skeleton.md` §4。

环境：MacBook `10.10.10.2/24` 直连 Spark `10.10.10.1:8080`，`/readyz` 200，模型 `qwen4-35b-a3b@nvfp4@local`。联调期间服务端临时关闭鉴权；重新开启后客户端需配置 `GAMMA_SKYDIVE_TOKEN`。

| 项 | 实测 |
|---|---|
| `/v1/step` 首动作（单并发，1280×800 合成图） | 0.47–0.72 s |
| `options.max_actions` | 服务端截断并回 `end.reason=step_done` |
| 同 `session` 两个在飞请求 | 一个 200、一个 409 |
| 4 路并发 | 约 1.57 s |
| 8 路并发 | 分两波，约 1.55 s / 3.05 s，排队而非拒绝 |
| 20 路突发 | 12×200 + 8×429，`Retry-After: 1`，`msg=inference queue is full` |
| 参数约束 | 缺字段、`step` 越界、`task` 2001 字、元素 121 条、历史 9 条、`session` 65 字、`caps=[]` → 400；图像长边 2000 px → 413 |
| `data:` 前缀图像、120 元素 + 8 条历史 | 均接受 |
| `note` 事件 | 收到并保存，下一步回传 |

客户端侧复跑（2026-12-17）：`StepClient` 改为按字节切行后，`act` / `note` / `end` 均按预期送达；一次 40 步 `dry_run` 里模型给出 `open` / `click` / `wait`，`open` 在 `dry_run` 下不产生副作用，`click` 遇到元素快照变化时按 `stale_target` 中断本步。

暂停与空回复复跑（2026-12-17）：8 步 `dry_run` 运行中注入三次同一位置的 `mouseMoved`，`paused: user input` 立即出现；停止 1 s 后再按一次 Esc，日志出现 `resumed`，下一步重新取了新帧（`f_45`）并丢弃暂停前的剩余动作。此后模型连续 3 步只回 `note` 不回动作，循环在 `no_progress` 处结束（`steps 4`），不再跑满预算。

`drive` 真实注入复跑（2026-12-17）：五个任务全部注入真实事件并核对结果——访达打开并点击边栏「下载」（窗口落在 `~/Downloads`）、TextEdit 输入 `hello skydive`（AppleScript 读回一致）、Safari 打开本地页面点击按钮（AX 读到「状态：已点击」）、访达边栏点「应用程序」（窗口落在 `/Applications`）、TextEdit `Cmd+N` 新建文稿并输入（`未命名2` 内容一致）。修复前这些路径会卡在标签为空、`type` 无目标被拒、`press` 缺修饰键码三处；修复后无假 `stale_target`，`done` 前 `/v1/verify` 返回 `verify ok`。

优化后二次复跑（2026-12-17）：五个任务再次全部通过。服务端一次 `verify_parse_error` 被客户端拦下后，下一步重试得到 `verify ok`；`actions` 超过 8 条时服务端返回 400，客户端已按 8 条截断。

服务端更新后三次复跑（2026-12-17）：`wait` 已按毫秒输出（`wait 1000` / `wait 500`），步内开始下发 `note verify_rejected: …` 作为纠偏提示，`/v1/verify` 连续返回 `verify ok`，未再出现 `verify_parse_error`；`actions` 上限已放开，10 条与 20 条均返回 200（空数组仍为 400）。五次任务四次一次通过；TextEdit 那次失败是应用自动把句首字母改成大写，校验正确驳回 `done`，与客户端无关。

服务端当前实现与 `docs/server-skeleton.md` 的偏差（契约以服务端文档为准，待服务端修正）：

- `/v1/verify` 要求 `actions` 至少 1 条，空数组返回 400 `bad_request`；`docs/server-skeleton.md` §4.4 只标注「必填」，未写明非空。`ok=false` 的回包新增 `status` 字段（如 `rejected`），客户端忽略该字段。
- 步内 `note verify_unavailable` 在服务端更新后未再出现，改为 `note verify_rejected: …`；两者语义不同，客户端都按普通 note 保存并回传。
- 404 / 405 返回 `{"detail": ...}`，不在 `docs/server-skeleton.md` §4.6 的错误码表内。
- `/metrics` 缺 `cua_grammar_violations_total` 与 `vllm:num_requests_running`；`cua_tokens_total` 恒为 0；`model` 标签为 `qwen4-35b-a3b`，与 `X-Model-Version` 不同。
- JSON 解析先于 token 校验：错误 token + 非法 JSON 返回 400 而非 401。

### 13.2 服务端网关化后的客户端验证（2026-12-18）

服务端已按 CLIENT-HANDOFF v1 降级为 `POST /v1/chat/completions` 原始模型网关，旧 `/v1/step`、`/v1/plan`、`/v1/verify` 返回 404，旧偏差清单不再适用。客户端改造与验证结果：

- 新增 `Prompt.swift`、`ActionsGrammar.swift`、`CompletionStream.swift`、`VerifyParser.swift`；`Protocol.swift` / `SSE.swift` 重写为 chat completions 线协议与 SSE chunk 映射；`StepClient` 替换为 `ModelClient`；`Loop.swift` 改为客户端解析、校验、笔记维护与 `done` 双图校验；`BenchRunner` 改走 `/v1/chat/completions`。
- 构建：`cd client && swift build` 成功；`swift run self-check` 574 passed, 0 failed。
- 实机冒烟（`10.10.10.1:8080`，2026-12-18）：`/readyz` 200 且 `warmup=true`；`gamma-skydive doctor` 全绿；非流式 `POST /v1/chat/completions`（`enable_thinking=false`）返回 `ok`；旧 `/v1/step` 返回 404；`gamma-skydive bench --manifest bench/stepbench/manifest.json --runs 3` 12/12 通过，首动作 p50 161 ms、p90 223 ms（首次冷跑 4/4，p50 574 ms、p90 643 ms）。
- arenabench 尚未在新网关下复跑；`dry_run` 实机任务与 `done` 双图校验的实机路径待复跑确认。

## 14. 未决问题

- 原生壳（已实现悬浮输入/进度/确认面板与全局快捷键，见 §3.1）：尚未打包 `.app`（当前为 SwiftPM 可执行 + accessory 激活策略）；无菜单栏托盘与权限引导；全局快捷键固定为 `⌥Space` / `⌥.` 不可配置；按设计无主窗口、无全屏目标高亮 overlay；确认卡片目前只提供鼠标点击（「允许一次」/「拒绝」），无键盘快捷键
- 多显示器：单会话是否允许跨屏；元素编号是否按屏分段
- 进程级注入（`background`）：是否在后续版本支持「不抢光标、不抢焦点」的执行方式
- 本地小模型兜底：是否用 2–4B 模型处理"滚动/按键/重复"以省去网络往返
- 权限申请流程：首次启动的引导与拒绝后的降级路径
- 批量动作上限：默认 3 条是否合适（当前由客户端本地截断）
- 规划：纯文本 chat 规划请求未接入调用点（`/v1/plan` 已移除），是否恢复「每 4 步重述状态」待定；429/503/504 退避重试与空回复 temp 0 重试已接入
- verify 失败语义：`unknown`/空/异常按无结论 fail-open、连续 `no_progress_limit` 次 `reject` 以 `failed` 结束；是否对高风险管理动作强制拦截待定
- 提示词与 token 预算：服务端不再装配提示词，`Prompt.swift` 文案、`ActionsGrammar.swift` 与 `prompt.*` 默认值需按 stepbench/arenabench 结果迭代
- 画布类应用：Numbers 单元格不通过 AX 暴露，元素表里没有可点的单元格；是否引入 AppleScript 兜底待定；坐标网格已实现（`prompt.coordinate_grid`，默认关闭）
- 浏览器网页内容：Chrome 实测网页正文位于 `AXWebArea` 子树中，已通过仅保留网页子树解决浏览器外壳挤占元素表的问题；Safari 同样完整暴露网页表格、链接与静态文本。Feishu/Lark 等 Electron 应用在提升 `AXEnhancedUserInterface` 后才暴露内容区无障碍树（消息列表、聊天文本、输入框可见，见 §4.2）；该标志为应用级设置，首次读表有约 300 ms 等待，是否需要 OCR 文本元素兜底待定

## 15. 变更记录

| 日期 | 变更 | 原因 |
|---|---|---|
| 2026-12-16 | 创建骨架 | 初版架构约定 |
| 2026-12-16 | 观测新增 `frame_id` / `capture_ts` / `cursor` / `held`；上行元素表改为只发中心点；`transport.base_url` 默认指向 `http://10.10.10.1:8080` | 与服务端 v0.2 契约对齐，支持 MacBook 直连 Spark |
| 2026-12-16 | 采集改为 256×160 亮度网格变化门控 + 心跳帧 + 64 帧环形缓冲；图像改 JPEG q70、长边 1280；元素表与帧强绑定并新增 `stale_target`；新增 `elements` / `input` 模块与 `focus`、`type #N` 语义；安全门补输入注入与用户优先实现；执行模式限定 `dry_run` / `drive`；错误码表与重试规则按 `executed_any` 收敛；配置键按上列默认值重写 | 对齐 OpenSkydive 客户端实现经验，并固定首版可落地范围 |
| 2026-12-16 | 未决问题移除「语言与壳」，改为「原生壳尚未实现」 | 语言已定，壳仍待做 |
| 2026-12-16 | 骨架落地为 Swift Package（Core / Platform / Transport / CLI / SelfCheck）；§1.3 固定 macOS 13+ 与 Swift 6；§3 改为实际目录并新增 §3.1 命令行入口；`Frame.display` 改为嵌套对象；`SessionState.status` 补 `idle` / `stopping`；§5 接口同步为 `capture.latest(after:wait_ms:)`、`capture.quiet_for`、`transport.step/verify`、`input.plan(action, mapping, held)`、`executor.run(..., table)`、`loop.run(task, session)`；§9 明确整窗打码在采集管线内完成、不走上行字段；§10 增加 `GAMMA_SKYDIVE_TOKEN`；§13 增加 `self-check` | 实现与文档对齐；CLT 环境无 XCTest，检查改为自检二进制 |
| 2026-12-17 | 新增 §5.1 HTTP 接口与 §13.1 联调结论；明确 `/v1/plan`、`/metrics` 未使用；改正重试、`connect_ms`、`transport.retries`、流中断与 verify 失败的描述；SSE 要求保留空行且不提交未闭合尾事件；未决问题补规划/重试与 verify 失败语义 | Spark 实机联调确认客户端实际契约与行为，修正文档与实现不一致处 |
| 2026-12-17 | 按 §5.1 实现字节级 SSE 分帧（不再用 `AsyncBytes.lines`），未闭合尾事件丢弃；CLI 支持 `--key=value`；AX 元素引用缓存改 FIFO，避免随机淘汰当前表 | 实机复跑暴露三个实现问题：空行被吞导致事件不触发、布尔参数吞掉下一个参数、缓存淘汰可能命中刚建的表 |
| 2026-12-17 | 补暂停恢复：`SessionState` 记 `pausedAt` 并提供 `canResume(now:hold:)`；Esc 在暂停满 1 s 后恢复，1 s 内连按两次仍为停止；恢复后作废本步剩余动作并重新观测；`no_progress` 增加「连续 3 步无任何动作行」判定 | 实机 8 步复跑中用户输入触发的暂停无任何恢复路径，进程会一直等下去；同时模型连续空回复时旧判定因帧 `hash` 每帧变化而不触发，白跑满 12/40 步预算 |
| 2026-12-17 | AX 元素表改广度优先遍历；行/单元格标签回退取子节点文本（250 ms 预算，未取到留空）；`label` 为空不再判 `stale_target`；`type` / `press` 无元素目标时走全局键盘事件；`KeyCodes` 补齐 `cmd` / `shift` / `alt` / `ctrl`；`/v1/verify` 改传会话级最近 10 条动作、`before` 取最后动作那一帧、无动作时跳过；`done` 校验失败后同一步的 `end.reason=done` 不再终止；`end.done|fail` 收尾的步骤补记日志 | `drive` 实机跑五个任务暴露：深优先遍历在 800 ms 预算内只拿到 3 个元素、访达侧栏行标签为空导致模型盲点编号、`type`/`press` 无目标被 runner 拒绝、`press cmd+n` 因缺修饰键码失败、`done` 在下一步才出现导致 `/v1/verify` 收空 `actions` 被 400 拒绝、`end.done` 绕过客户端校验闸门 |
| 2026-12-17 | 重复动作守卫改为只看动作文本：连续 `no_progress_limit` 步相同写 `notes` 提示，连续 `2 ×` 仍相同才终止；判定不再包含帧 `hash` | 原判定要求「动作相同且帧 `hash` 相同」，而 `hash` 每帧都变，访达任务里模型连点同一位置 6 次也没触发守卫 |
| 2026-12-17 | `/v1/verify` 的 `actions` 上限降为 8 条；AX 遍历前把单次调用超时设为 250 ms，应用无窗口时最多重试 3 次（间隔 150 ms） | 服务端对 `actions` 超过 8 条返回 400；应用刚启动时 AX 只拿到菜单栏 3 个元素，模型只能按坐标盲点 |
| 2026-12-17 | 把 `ok=false` 且含 `verify_parse_error` 的校验回包按无结论处理（fail-open）；连续 3 次真驳回 `done` 时以 `failed` 提前结束 | TextEdit 任务里服务端先正确驳回大小写不符，随后连续回 `verify_parse_error`，客户端当成永久拒绝，空转到步数上限 |
| 2026-12-17 | 联调记录更新：服务端已修 `verify_parse_error`、`wait` 毫秒输出、`actions` 上限放开（≥20 条 200）、新增步内 `note verify_rejected`；客户端把 `actions` 仍截断为 8 条 | 按修复后的服务端三次复跑核对，文档删除过期的「服务端上限 8 条」与 `verify_unavailable` 偏差描述 |
| 2026-12-17 | §3 目录与 §3.1 新增 `bench` 子命令（`Bench.swift` / `BenchRunner.swift`）；新增 `docs/bench.md` 固化 manifest、expect 与报表契约；自检覆盖基准评分；`BenchRunResult` 的 Swift 字段改名 `scenario`，编码键仍为 `case` | `bench` 已进入客户端构建但缺契约文档，且 `case` 作字段名无法编译 |
| 2026-12-17 | history 改为语义动作 + 统一结果前缀（`ok` / `FAILED:` / `DENIED:` / `DECLINED` / `parse_error:`，无变化追加 `NO EFFECT:`）；新增无变化检测与「连续无效步」早停；`open` / `wait` / `press return` / `press escape` 结束本步；新增 `select` / `append` 动词与 AX 选项选择、`Cmd+Down` 追加；点击可配悬停与按住时长；AX 增加无控件窗口缓存；新增 `ax.no_controls_ttl_ms`、`input.click_hover_ms`、`input.click_hold_ms`；`recorder.save` 同时落盘元素表原文 | 模型只能看到 `ok` / 动作原文，无法区分「没执行」与「执行了但没生效」，也没有下拉选择和追加文本的安全路径；画布类窗口每步白等 AX 预算 |
| 2026-12-17 | §3 新增 `ArenaBenchRunner.swift`；`bench` 子命令新增 `--arena` / `--mode` / `--yes`，完整任务基准复用主循环并按 outcome 判定；§13 基准改为 stepbench + arenabench；新增仓库级 `bench/` 目录与 `bench/run.sh` 结论入口 | 需要把「完整任务能否做完」纳入客户端基准，并与单步基准共用一套测试结论 |
| 2026-12-17 | 元素表新增去重（`ElementCompaction`）：同标签、较小盒子被覆盖 ≥ 80% 的 `row` / `cell` / 静态文本只保留最具体的一条；访达图标视图的 `AXImage`（带标题且有 `AXOpen` / `AXPress`）以 `role=image` 进表 | 实测访达侧栏每个条目的 row/cell/text 三份回声占掉 120 条预算的一半，且图标视图里的目标文件因 `AXImage` 不在白名单而完全进不了元素表，模型只能盲点 |
| 2026-12-17 | §4.2 遍历改为「按窗口顺序、窗口内广度优先」：前台窗口先走完再走后台窗口，候选上限放宽到 `ax.max_elements × 2` 后再去重截断；§7.2 增加 `enter` 与 `return` 等价的键名说明 | 实测访达同时开多个窗口时，一次跨窗口 BFS 会让后台窗口的浅层行挤掉前台窗口里的文件图标，120 条表里看不到目标文件；模型习惯写 `press enter`，原先被 DSL 拒绝 |
| 2026-12-17 | §14 新增两项未决：菜单栏未进元素表、画布类应用（Numbers 单元格）无可点元素 | 复测观察到模型只能凭截图点菜单栏，以及 Numbers 画布上的盲点坐标 |
| 2026-12-17 | `type #N` 对单行文本控件（`textfield` / `searchfield` / `combobox`）改为整值替换 `AXValue`，不再依赖选区；重复步与无效步守卫改为按意图签名（动词 + 角色 + 标签 + 按键 + 文本）判定，忽略每帧变化的元素编号与坐标；点到不可用元素或重复无效动作时把操作提示前置到 `notes` | 访达改名时应用只预选主名，`type` 走选区替换后残留扩展名，后续退化为追加，20 步内堆出 `q4-report.txt.txt.txt.txt`；元素编号每帧变化使原守卫几乎不触发，模型连点不可用工具栏元素也无法自救 |
| 2026-12-17 | `type #N` 单行控件 AX 写值失败时改为 `cmd+a` + 键盘输入；`open` 支持在 home / Desktop / Documents / Downloads 下按名称解析文件夹；客户端把 `当前窗口：<title>` 与键盘路径提示前置到 `notes`，到达一半步数预算或首次无变化时注入一次 | 20 步复跑显示改名已能一次完成，但模型反复把文件复制回同一目录、把侧栏「文稿」「iCloud 云盘」当成目标，并在工具栏不可用元素上连续点击；客户端需要在观测里补窗口位置并在卡住时给出可执行的键盘路径 |
| 2026-12-17 | §7.3 键名说明补 `esc` 与 `escape` 等价；DSL 与键码表接受 `esc` | 提示词更新后模型写出 `press esc`，此前被 DSL 拒绝为 `unknown key`，白白消耗一步 |
| 2026-12-17 | §4.5 `via` 增加 `ax-select+commit`；§7.1 / §8.4 `select` 对 `combobox` 在写值后补真实点击 + Return 提交 | 实测 TextEdit「字体大小」combobox 接受 AXValue 写入（读回 18）但不应用到文档，`AXConfirm`、聚焦后键入都无效；真实点击控件再按 Return 能提交，`textedit-format` 由 0/2 变为 2/2 |
| 2026-12-17 | 重复步签名的坐标分量移除，点类动作只按动词计入意图 | 代码与 §6 约定的「忽略每帧变化的元素编号与坐标」不一致，模型换个点击点就重置计数，40 步内 `no_progress` 从未触发 |
| 2026-12-18 | §4.2 元素表在标签回填后增加第二次折叠（`link` > `cell` > `row` > `text`）；§14 记录 Chrome 网页内容不暴露 AX、网页基准改用 Safari | Safari 本地网页用例初版有 120 条元素，重复的 `cell "下载回执"` 挤占表并让模型点到单元格边缘，链接 `#20` 被埋没；二折后降到 45 条、链接明确可见，`web-order-download` 3/3 通过 |
| 2026-12-18 | §4.2 元素表最终编号改为按窗口、行（`box.y` 每 8 px 分桶）、列（`box.x`）的阅读顺序；§7.4 补编号顺序说明 | 计算器表达式文本宽度变化后盒面积超过按钮，原按面积降序编号让显示文本从 `#23` 跳到 `#1`、全部按钮编号 +1，跨帧编号抖动导致模型沿用旧编号点错；改后同一界面跨帧编号稳定 |
| 2026-12-18 | §8.4 全局 `type` 的 unicode 事件改为逐字符投递 keyDown/keyUp | 实测一个 `CGEvent` 携带多字符被 AppKit 只消费首字符，`type "125*16-375"` 只输入了 `1`，计算器无法通过键盘完成任务 |
| 2026-12-18 | 新增 `GammaSkydiveShell`（`gamma-skydive-shell`）悬浮输入/进度/确认面板与全局快捷键；`ScreenCapturer` 新增 `excludedWindowIDs` 并在 `SCContentFilter` 中排除壳窗口，面板 `sharingType = .none`；`UserInputTap` 新增 `shouldIgnore`，`ObservedInput` 新增 `modifiers`；`Loop` 在等待确认时响应停止请求；隐藏主菜单支持标准编辑快捷键；§1.1/§3/§3.1/§4.1/§5/§6/§8/§9/§10/§14 同步 | 实现只含悬浮输入框与下拉过程的壳，且壳不干预 agent client 的截图与正常运行 |
| 2026-12-18 | 悬浮壳新增左侧拖动握把（全部状态可用）与执行中移动光带/描边高亮；新增 `--full-access` 启动参数，对 `Confirm` 决策自动允许并在时间线/日志记录，mode 按钮显示 `<mode>·全权`；§3.1/§8.1/§10 同步 | 用户要求面板可拖动、运行时增加光影移动效果，并提供启动时指定的完全权限模式 |
| 2026-12-18 | `capture.latest` 超时后回退到环内最新帧；纯 `scroll` 步用前后元素表视口签名判定无变化；`scroll` 意图签名只取 `dy`；§7.1 明确 `dy` 正负方向；§5/§6 同步；`self-check` 补滚动无变化、布局变化与反向滚动用例 | Amazon 搜索任务记录显示：模型反复用负 `dy` 在页面顶部空转，动态像素变化使 `NO EFFECT`/`no_progress` 始终不触发，且 `latest` 与 1 s 心跳竞态导致 4 个 step 无日志地白丢，最终耗尽 40 步 |
| 2026-12-18 | §2 运行时拓扑细化为分层模块图并新增 §2.2 一次任务时序（生成流、逐行执行、`done` 双图校验、fail-open） | 文档需要完整呈现当前客户端分层与请求时序 |
| 2026-12-18 | v0.9：服务端降级为原始模型推理网关（唯一接口 `POST /v1/chat/completions`，`guided_grammar` 约束输出、关闭 thinking、SSE `delta.content`）；客户端新增 `Prompt.swift` / `ActionsGrammar.swift` / `CompletionStream.swift` / `VerifyParser.swift`，`Protocol.swift` / `SSE.swift` 重写，`StepClient` 替换为 `ModelClient`，`Loop.swift` 改客户端解析、校验、笔记与 `done` 双图校验，`BenchRunner` 改走新接口；接入 429/503/504 退避重试、504 降 `max_tokens` 重试、空回复 `temperature=0` 重试、`finish_reason=length` 丢尾行、`say` 写笔记；新增 `prompt.*` 配置，`transport.retries` 默认 3；重写 §1–§6、§10–§14；自检 574 项通过 | 服务端已按 CLIENT-HANDOFF v1 改造，提示词与校验逻辑迁入客户端，旧 `/v1/step` `/v1/plan` `/v1/verify` 已移除 |
| 2026-12-18 | §4.2 前台应用改用系统级 `AXFocusedApplication` 解析（回退 `NSWorkspace`）；浏览器只保留 `AXWebArea` 子树元素（无网页元素时回退全量）；`scroll` 对顶部 140 px 内的浏览器外壳元素改用截图中心滚动；§7.1 / §14 同步 | 主线程阻塞在采集等待时 `NSWorkspace.frontmostApplication` 滞后，截图已切到新应用而元素表仍属旧应用；Chrome 元素表前 43 项被标签栏/书签栏/地址栏占满且在其上滚动无效 |
| 2026-12-18 | §4.3 / §4.7 / §6 / §7.4 / §10：`prompt.max_tokens` 默认 320、`prompt.max_elements` 默认 120、会话笔记上限 800 字符；`done` 校验始终执行（无动作时 `actions` 记 `(无)`），校验提示词改为结合动作记录与前后两图核对；system 规则补多步骤推进、浏览器列表页滚动/`cmd+[` 返回/页面内搜索、坐标点击兜底、`say` 记录多条目不得编造混拼等原则；§13 自检 575 项 | Amazon/飞书多步骤任务实跑：128 token 截断商品总结、200 字符笔记放不下 5 条商品；模型在首页提前 `done` 且无动作时校验被跳过；模型误点商品详情页触发验证码、反复点浏览器外壳 |
| 2026-12-18 | §14 更新浏览器网页内容未决项：Chrome 通过 `AXWebArea` 可读网页内容，网页子树过滤已落地；记录 Feishu/Lark `AXWebArea` 仅暴露侧栏、聊天内容需截图坐标交互 | 实机核对 Chrome 与 Feishu 的 AX 树表现 |
| 2026-12-18 | system 规则把 `scroll` 示例改为像素量（`scroll #N 600`，可用 300–600），`open` 示例补 `open "飞书"`，新增「完成信息收集后若任务还要求发送/提交必须继续操作」；`done` 校验驳回前置提示追加「请执行未完成的下一步动作，不要再次输出 done」；§4.3 / §6 / §7.1 同步 | 实跑中 `scroll #N 3` 被按 40 px/行换算为 1 行，模型用了 10 步才滚动约 200 px；模型收集完商品后直接 `done` 而跳过飞书发送，且被校验驳回后仍连续输出 `done` |
| 2026-12-18 | §4.3 / §10：`prompt.max_tokens` 默认 320 → 512；system 规则要求 `say` 笔记与待发送消息简洁（每级条目只写序号、截短标题、价格与评分，总长 ≤ 300 字） | 实跑中模型尝试输出含多条商品的长 `say` 时触及 320 token 上限，`finish_reason=length` 丢弃未换行尾行，连续出现空回复（`no_progress: model returned no actions`） |
| 2026-12-18 | §7.1 / §7.4：`click` 对文本输入类元素不再走 `AXPress`，改为真实点击；`type #N` 写 AX 值前按 `AXPlaceholderValue` 剥掉占位文本；§6：稳定期增加距动作至少 `settle_quiet_ms` 的宽限，本步只聚焦文本输入控件时跳过 `NO EFFECT` 判定；§4.3 system 规则补按顺序累积条目、输入框 `click #N` + `type "内容"` + `press enter` 与勿点聊天标题等说明 | 飞书聊天输入框暴露 `AXPress` 但点击无效且 `AXValue` 含占位文案：`click #100` 连续 3 次 `NO EFFECT` 触发 `no_progress`，`type #100` 把占位文本写进输入框；`press enter` 发送后 5 ms 内即判无变化导致模型以为发送失败并继续乱点 |
| 2026-12-18 | §4.2 遍历前对目标进程提升 `AXEnhancedUserInterface`（每进程一次，新提升时等待 300 ms）；`Element` 新增 `focused` 字段、元素表行追加 `(focused)` 标记、文本类 `value` 按 `ElementRole.displayValue` 剥掉占位文本（`type #N` 写值复用同一函数）；§7.4 / §11 同步 | 飞书重启后 AX 树只剩 21 个原生外壳元素，聊天列表、消息文本与输入框对模型不可见；Electron/Chromium 应用需该标志才填充内容无障碍树；输入框占位文本被当成真实内容展示 |
| 2026-12-18 | §6：无变化判定的动作时间戳改由首个改屏动作设置（`say` 等不改屏动作不设置）；引用不存在编号的 `stale_target` 在 `notes` 前置可用编号/坐标点击提示；`done` 校验 `actions` 从尾部 8 条扩到 24 条；§4.3 system 规则明确编号只能取当前 `[elements]`、不得编造 `#0`、`(focused)` 控件可直接 `type`、目标会话未打开先点会话条目而已打开时勿点顶部标题/联系人名/头像；§13 自检 579 项 | 飞书实跑中同一步 `say` + `open "飞书"` 误报 `NO EFFECT`（拿 `say` 的时间戳比较画面）；模型在飞书中反复点聊天标题打开资料卡，并在元素表为空时连续编造不存在的编号；跨应用多步骤任务的动作记录 8 条不足以让校验看到早期步骤 |
| 2026-12-21 | §4.3 system 规则补 `move` / `drag` / `focus` / `point` 语义与「已完成并要求 done 时不再点保存/提交/加入按钮」；§13 自检 584 项；`PromptChecks` 补对应断言 | stepbench 112 用例首跑中 6 个 `move` 用例被模型输出为 `point`（prompt 未定义 `move` 且把 `point` 描述为只标记位置），`shop-done` / `textedit-done` 在可见操作按钮时误点按钮 |
| 2026-12-21 | §4.3 system 规则补 Preview 调整颜色面板（`alt+cmd+c`、曝光/饱和度、`cmd+s`）、访达重命名选中项与批量改名、终端单行命令/`mdfind`/`pbcopy`/`wait`/勿装包、Numbers 导出 `.xlsx` 与表格单元格编辑（`NO EFFECT` 后直接 `type`、连续列 `type` + `press enter` 下移、`正在编辑` 时勿再点）；§6 / §8.4 表格单元格加入 `ElementRole.focusRoles`：`click` 跳过 `AXPress` 直接真实点击、聚焦类点击跳过无变化判定；§13 自检 591 项；`PromptChecks` 补对应断言 | arenabench 首轮基线（4/12）复盘：Preview 用例模型误点检查器或旋转；访达批量改名选中项错位；剪贴板用例 `find /` 卡住且命令拆步；Numbers 用例因 `open -na --args` 打开方式导致画布空白，修复后单元格 `AXPress` 返回成功但未选中导致后续 `type` 落空、模型反复点击同一单元格 |

| 2026-12-21 | §4.3 system 规则补：每步必须有操作界面的动作、勿连续多步只输出 `say`；终端先看当前输入行、残留或 `command not found` 先 `press ctrl+u` 再整条输入；PDF 用 `PDFKit` JXA 或用「预览」；TextEdit `cmd+s` 保存与查找替换收尾；Numbers 应用名 `Numbers Creator Studio`、已有 `.xlsx` 改后须「文件」>「导出为」>「Excel…」→「保存…」→ `cmd+shift+g` →「导出」→「替换」、新建工作表用「插入」>「工作表」勿点「复制工作表」、合计用公式勿心算、时长按天存储用 `=D3*24*F3`、公式错误时直接 `type` 新公式；§6「静默步」改为「没有 `say` 之外的有效动作行」（只回 `say` 也计入），同步 §6 容错表与 §3 容错行；`Loop` 新增 `StepContext.sawNonSayAction`；§13 自检 605 项；`PromptChecks` / `LoopChecks` 补对应断言 | arenabench 第二轮复盘（6/12，falseDone 1）：Numbers 三例均未把改动导出写回原 `.xlsx`，`unique-names` 已填对却 verify 失败；`time-product` 脑算公式被报「公式错误」后反复点单元格；`netincome` 大量只发 `say`、误点「复制工作表」且心算求和错误；`textedit-replace-text` 替换后连点「全部」且从未 `cmd+s`；`secret-path-clipboard` 重复 `type` 把命令叠加成 `command not found`；`authors-table` 无 `pdftotext` 时反复 `say` 且 `open "Numbers"` 解析失败 |
| 2026-12-21 | §4.3 system 规则把 Numbers 导出改为终端 `osascript -e 'tell application "Numbers Creator Studio" to export front document to POSIX file "/完整路径/文件名.xlsx" as Microsoft Excel'` 一次导出覆盖（保留菜单路径作为备选），明确 `cmd+s` 不会写回 `.xlsx` 且填好单元格或只按过 `cmd+s` 不得 `done`；终端规则改为已显示完整命令只按 `press enter`、空输入行勿按 `ctrl+u`、`for>`/引号未闭合等续行提示先 `press ctrl+c`、只有 `command not found` 残留时才清行并把 `type` + `press enter` 放同一步；`done` 校验要求本地文件保存/导出证据且 Numbers 任务只有 `cmd+s` 时 `reject`；`Loop` 对任务文本含 `xlsx`/`excel` 的校验驳回追加 Numbers 导出提示；`OpenTarget` 补本地化系统应用别名（`终端`/`Terminal`、`文本编辑`、`预览`、`计算器`、`备忘录`）；§6 静默步含仅 `say` 的步；§7.1 / §7.4 同步；§13 自检 612 项；`PromptChecks` / `LoopChecks` 补对应断言 | arenabench 第二轮复盘（基线 6/12，`falseDone=1`）：Numbers 三例均未把改动导出写回原 `.xlsx`，`unique-names` 已填对却 verify 失败；`time-product` 公式报「公式错误」后反复点单元格；`netincome` 大量只发 `say`、误点「复制工作表」且心算错误；`textedit-replace-text` 替换后连点「全部」且从未 `cmd+s`；`secret-path-clipboard` 重复 `type` 把命令叠加成 `command not found`；`authors-table` 无 `pdftotext` 时反复 `say` 且 `open "Numbers"` 解析失败；回测中 `ctrl+u` 指引过强导致终端的访达用例连续 `ctrl+u` 触发无进展守卫，已改为仅在有残留文字时清行并支持 `ctrl+c` 退出续行提示，回测 8/12、`falseDone=0`、无回归 |

| 2026-12-21 | §4.3 system 规则补：Numbers 修改已有 `.xlsx` 优先终端 `osascript` 确认文档、`set value of cell` 直写单元格并 `export` 覆盖（不要逐格点击界面）；填完表格前勿切终端、填好并提交后下一步才 `open "终端"` 导出、勿反复点已填单元格/按 enter/用 `cmd+s`；时间列 SUM 报「公式错误」时用 `SUM(HOUR(...))+SUM(MINUTE(...))/60` 乘时薪或直接填数值、勿改无关汇总单元格；新建工作表用最顶部菜单栏「插入」>「工作表」并取消标题行/标题列；公式显示数值或「公式结果」即生效、勿再点单元格或公式栏「好」；TextEdit 查找栏先展开「替换」，上方搜索框/下方「替换为」框用 `type #N` 整值写入、勿写反或叠加；`Loop` 静默步后前置「下一步必须输出界面动作」提示，新增两步交替重复（`A→B→A→B` 达 `no_progress_limit`）收尾提示（仅提示、不终止）；§4.7 / §6 / §11 同步；§13 自检 629 项；`PromptChecks` / `LoopChecks` 补对应断言 | arenabench 第三轮复盘：基线 8/12、`falseDone=0`，Numbers 三例仍 `verify failed`（模型在单元格/公式栏交替点击、未切终端导出），`authors-table` 的 `setup` 因 `osascript quit saving no` 在有未保存文档时挂起 15 s 超时；修复为 `pkill -9` 清理后回测 8/12、`falseDone=0`、无回归，`textedit-replace-text` 一度因模型把 `text` 写入「替换为」框并叠加成 `testtest` 回归，补 TextEdit 查找栏字段顺序提示后恢复通过 |
| 2026-12-21 | §7.1 / §8.4 补充 `open` 的激活语义：开启激活时打开回调后用 `activate(options: [.activateAllWindows])` 把目标应用拉到前台，并等待目标 PID 成为前台（最多 1.5 s + 200 ms）后才返回；§13 自检保持 629 项 | 第四轮 Numbers/作者表定向优化中，`open "终端"` 返回时下一帧有时仍显示 Numbers，导致模型继续操作旧窗口；该激活等待保留，其余未带来通过率提升的 Prompt / Loop / manifest 改动已回退 |
| 2026-12-22 | §4.2 新增终端前台窗口 `textarea` 特例：frame 先裁剪到 `frame.mapping.display` 可见范围再换算截图坐标，`value` 保留末尾最多 4000 字符（不再按 60 字符截断）；§7.4 同步；§4.3 system 规则把 PDF 读取改为终端一条 `for` 命令一次读取目录内全部 PDF（`ObjC.import("PDFKit")`、前 13 行与邮箱行 `awk` 过滤、`$f` 放单引号外、第一作者取作者行最左姓名、邮箱按拼音对应、textarea 约 4000 字符不滚动终端）；Numbers 新建/修改 `.xlsx` 改为直接在终端 `osascript` 一步建表（`make new document`、`set value of cell "A1"/"B1"/"C1"` 表头、`A2` 起数据、`export d`）并写完整单位、导出无输出即成功直接 `done`；`verifyTemplate` 补「未指定条目数量时以动作记录实际读取并写入/导出的条目数为准，不得脑补」；§13 自检 631 项；`PromptChecks` 同步断言 | arenabench 第七轮 `osw-authors-table` 复盘：Terminal 的 `AXTextArea` frame 顶部越界导致文本区不进元素表、模型只能截图读小字；旧窗口与会话恢复污染终端与 Numbers 状态；JXA 模板缺 `ObjC.import`、第一作者取错、单位简写、Numbers 导出 xlsx 行偏移与 verify 误判导致长期失败；修复后单测 3/3、全量 9/9 通过、`falseDone=0` |
| 2026-12-22 | §4.2 浏览器元素表过滤改为按窗口过滤（含 `AXWebArea` 的窗口只留网页子树、无网页的原生保存/打印窗口保留全量、有焦点窗口时丢弃后台窗口）；§4.3 补 Chrome 地址栏/密码页/保存 PDF、TextEdit 保存/对齐/字体/导出 PDF、终端安全递归复制与作者表读完立即导出等 system 规则说明；§15 本行 | arenabench 第八轮：Chrome 密码与网页导出 PDF 因原生保存窗口不含 `AXWebArea` 被过滤掉、地址栏不在元素表而失败；TextEdit 保存/对齐/字体/导出 PDF 与终端 `find -exec ... \;` 转义、作者表读完后只 `say` 等提示词缺口导致 8 个用例失败，回测由 11/19 提升到 16/19、`falseDone=0` |
| 2026-12-28 | 新增 `transport.endpoint`、`transport.cloud.base_url`、`transport.cloud.model` 与统一端点解析 `ResolvedEndpoint`；cloud 请求 `{cloud.base_url}/chat/completions` 并带 `Authorization: Bearer <GAMMA_SKYDIVE_CLOUD_API_KEY>` 与 `model`，local 保持 `{base_url}/v1/chat/completions` 不发送 `model`；缺 key 建立客户端前报错退出；`doctor` cloud 模式显示 endpoint/模型/api key 状态且不探测 healthz/readyz，`config check` 打印 active endpoint 与 base_url/model 且不打印 key；`arenabench` cloud 模式跳过 `/readyz`；`ChatRequest` 新增可选 `model`；统一调用方（`run` / `bench` / `bench --arena` / `doctor` / `config check` / 悬浮壳）；§3.1 / §4.3 / §5.1 / §10 / §13 同步；自检 686 项 | 日常开发需要在私有化 local 网关与 OpenAI 兼容云端之间按配置切换，同时不把 API key 写入配置文件或日志 |
| 2026-12-28 | 完整任务套件统一命名为 arenabench：目录迁至 `bench/arenabench/`，文档更名 `docs/arenabench-cases.md`，Swift 类型改为 `ArenaBench*`、执行器改为 `ArenaBenchRunner.swift`，CLI 改为 `bench --arena`（移除旧入口），`bench/run.sh` 改为 `--arena-only`；§2 拓扑、§3 目录与 CLI、§5.1、§13/§14 同步；自检 688 项 | 与 stepbench 并列命名完整任务套件，清理过期引用 |
| 2026-12-28 | 迁入 arena-restore 的视觉任务支持：`drag` 支持带中间点的连续曲线 `drag x1 y1 x2 y2 [x3 y3 ...]`（`Action.via`、`Action.line` 还原、最多 32 点、中间点越界校验、`EventPlanner` 按 ≤ 10 px 细分插值、`ActionsGrammar.ebnf` 增加 `xy` 规则）；`Loop.intentSignature` 对坐标寻址动作保留坐标、`drag` 保留完整点序列；§4.3 system 规则补曲线画布/单笔画与结算未达标 `fail` 约束，§4.4 补 `via` 示例；§6/§7.1/§7.2/§8.4 同步；`DSLChecks` / `EventPlanChecks` / `LoopChecks` / `PromptChecks` 补断言，`BenchChecks` manifest 21 case；自检 715 项 | 为 arenabench 的 Skydive-Arena 视觉任务（A2 画路救企鹅）提供曲线拖拽能力，并把坐标动作从「视为同一意图」改为按完整路径区分，避免连续不同落点的绘制被误判为重复步 |
| 2026-12-28 | 新增 `prompt.coordinate_grid`（bool，默认 false）与 `ScreenshotGrid.swift`：动作生成截图上传前可选叠加淡色坐标网格（每 100 px 细线 + 上/左边缘像素刻度，宽高与坐标系不变，JPEG q70 重编码；关闭时字节不变），`PromptBuilder.stepRequest` 按配置接入，`done` 校验双图不叠加；system 规则画布段落消融：移除曲线 `drag` 的固定数字坐标示例，落水改为先按 Z 撤销再按最新截图重新对齐雪面高度和缺口两岸后重画，补充截图到动作执行延迟与镜头滚动时以最新截图重新定位的提醒，并说明附图带坐标网格时按刻度读取/换算坐标；§3 目录、§4.3、§10、§13、§14 同步；`PromptChecks` / `ConfigChecks` 补断言，自检 734 项 | cloud 端点企鹅关 2 模型各 2 局全 FAIL：雪面 y 定位错 35–73 px、旧截图坐标用于约 2 s 后执行的 drag 导致笔画横移 45–160 px、固定坐标示例可能锚定输出、落水后提示鼓励画高导致悬空；坐标网格默认关闭不影响既有截图字节与 21-case 契约 |
| 2026-12-28 | 重复动作守卫：意图签名忽略 `wait` / `say` / `point` / `move` / `focus` 等不改屏动作，`[drag, wait]`、`wait`、`[drag, wait]` 计为连续相同 `drag`；纯 `wait` / `point` / `move` / `focus` 达 `no_progress_limit` 提示、`2×` 按 `no_progress` 终止；同一序列达 `no_progress_limit` 时提示「禁止原样重发，必须改变做法、改变坐标或先撤销」，超过阈值（`no_progress_limit + 1` 起）拒绝执行并记 `BLOCKED: duplicate action ...`（不记 `ok`），`2×` 终止；交替循环同样提示/拒绝/`2×` 终止，不误伤 `click → type → press enter` 三步序列；`press z`、方向键等合法重复输入有界放行；§4.7 / §6 / §11 / §13 同步；自检 740 项 | 企鹅关实跑证据（qwen 重复同一条 `drag` 5–10 次耗光墨水、deepseek `drag+wait` 与 `wait` 交替重复）显示旧守卫被 `wait` / `say` 打断且只提示不拦截，需在重复且无进展时拒绝原样重发并提前结束 |
| 2026-12-28 | A3 bench 状态事件反馈：新增 `BenchEvents.swift`（`BenchEvents.describe`/`merge`/`resolveLogPath` 与 `BenchEventLog` 字节 offset 增量读取）、`ArenaBenchCase.eventLog`（manifest `event_log`，可选、非空校验）与 `Loop.Deps.stepObservation`（可选钩子，每步构造 prompt 前调用一次，非空前置 `观察：<文本>` 到 `session.notes`）；`ArenaBenchRunner` 每局 setup 后 `seekToEnd`、每步注入新增事件合并结果；§3 目录、§4.7、§6、§13 同步；`BenchChecks` / `LoopChecks` 补断言，自检 759 → 840 项 | 视觉任务落水/生命/墨水/鱼数/撤销等状态不在元素表，模型看不到上一笔后果；以通用事件日志观察注记补齐反馈，不写游戏规则进 Core，钩子为 nil 时保持原行为 |
| 2026-12-28 | 新增 `loop.drift_compensation`（bool，默认 false）与 `loop.drift_compensation_max_px`（默认 400，0–1600）及 `DriftCompensator.swift`：坐标动作执行前同步取最新帧（`capture.latest(after: now, wait_ms: 0)`），灰度降采样金字塔 SAD 平移估计（纹理门槛、`best < zero * 0.8`、位移 6 px–上限），平移 `click` / `double` / `right` / `move` / `drag` / `scroll` / `point` 等坐标动作的全部坐标并 clamp，日志/历史使用平移后的动作行并 `emit("drift: ...")`；元素寻址与非坐标动作不受影响，默认关闭零开销；§3 目录与模块表、§6 主循环、§10 配置、§13 自检 809 项同步 | 模型截图与动作执行之间有 1–3 s 延迟，持续运动画面（游戏/视频/轮播/自动滚动）按旧截图坐标点击或拖拽会整体偏移；需要客户端通用、页面无关的屏幕漂移补偿能力 |
| 2026-12-28 | 新增 `DoneGuard.swift` 纯函数 `negativeConclusion(in:)`：`done` 文本明确表达目标未达成（中文未过关/未通过/未完成/失败/落水过多/超时/未达标/0 分等，英文 not passed/failed/timeout/not completed 等，大小写不敏感）时按 verify 驳回处理，排除 `全部完成`/`已通过验证`/`没有失败记录`/`没有超时` 等正向上下文；`Loop` 在 verify 前（无论 `verify_before_done` 开关）先跑守卫，命中时 `emit("done guard: rejected (<命中词>)")`、历史记 `FAILED: rejected_done`、`notes` 前置 `结论自相矛盾：…`、`blockedDones++` 与 verify 驳回共用计数，达 `no_progress_limit` 以 `failed` 结束（原因 `done rejected N times`）；`verifyTemplate` 补规则：任务要求达成目标/通过测试或通关关卡而截图显示未过关、失败、结算未达标、超时或结果明显未出现时必须 `reject`，不得因动作记录结束或模型自称完成输出 `ok`，即使动作记录看起来完整也 `reject`；§2.2 / §3 / §4.3 / §4.7 / §6 / §11 / §13 同步；自检 817 项（新增 DoneGuard 正反例 39 项、Loop 守卫 17 项、Prompt 2 项） | 线上 `falseDone`：模型 `done "结算画面显示：未过关 · 140/1000，结果：落水过多，落水5次，本次运行结束。"` 文本自写未过关却被 verify 判 `ok`，需客户端通用文本守卫拦下并在 verify 提示词中明确失败/未过关/超时结算必须 `reject`；未做真实驱动验证 |
| 2026-12-28 | 清除系统提示词与 DoneGuard 中的具体 case 耦合：`PromptBuilder.stepRules` 删除「在画布上作画或玩动态小游戏时…」整段 case 文案，`drag` 曲线说明改为通用的「可用于连续曲线拖拽」，截图到动作执行延迟/动态画面以最新截图重新定位保留为通用句；`DoneGuard` 移除 case 词 `落水过多`；`PromptChecks` 改为断言 `stepRules`/`verifyText` 不含 `雪地`/`落水`/`企鹅`/`墨水`/`画布`/`拱形桥`/`缺口`，`LoopChecks` 的 DoneGuard 样例改用通用否定短语并补 case 词不命中断言；§4.3 / §6 / §13 同步；自检 958 项 | owner 明确要求系统提示词不得与具体 case 耦合，case 专属规则只保留在 `bench/arenabench/manifest.json` 的任务文本中 |
| 2026-12-29 | 新增通用配置 `prompt.coordinate_grid_interval`（int，默认 100，校验 20–200）与 `prompt.thinking`（bool，默认 false）：`ScreenshotGrid.overlay` 增加 `gridInterval` 参数并用于全部网格线与刻度标签；`PromptBuilder.stepRequest` 按 `prompt.coordinate_grid_interval` 画网格、按 `prompt.thinking` 传 `chat_template_kwargs.enable_thinking`，`verifyRequest` 保持 `false`；§4.3 / §10 / §13 同步，`ConfigChecks` / `PromptChecks` 补断言，自检 958 → 977 项 | 感知与推理能力参数化：网格间隔可按画面尺度配置，动作生成可按需开启 thinking，默认行为与旧版一致；系统提示词正文与跨端字段契约不变 |
| 2026-12-29 | §10 / §13：`prompt.max_tokens` 校验范围 1–512 放宽到 1–8192（默认值保持 512），thinking 开启时建议调大；`ConfigChecks` 补 2048 / 4096 合法与 0 / 9000 非法断言，自检 977 → 982 项 | 真实 qwen 端点开启 `prompt.thinking` 时 512 token 被思考过程耗尽导致 `content` 为空（`empty reply: retrying with temperature 0`），需允许配置更大动作生成输出上限以实际启用 thinking |
| 2026-12-29 | §4.3：`PromptBuilder.stepRules` 在 `done` 收尾规则前新增一条通用目标优化规则（任务含评分/等级/排名/可选收集物或加分项或要求拿高分时，在完成全部必选要求的前提下主动争取可选加分与额外目标、优化结果质量，不只做到刚好过线；可选目标有失败风险时不影响必选目标，措辞不含具体 case/应用/游戏名词）；`PromptChecks` 补关键短语断言并把 `鱼`/`小鱼` 加入 case 禁用词列表；§13 自检 982 → 988 项 | 高分辨率配置下视觉关卡只做刚好能过的最少动作、不争取任务文本提到的可选加分目标，需一条完全通用的目标优化规则提升得分 |
| 2026-12-29 | 新增 `CoordinateRefiner.swift` 与配置 `loop.coordinate_refinement`（bool，默认 false）、`loop.coordinate_refinement_radius`（int，默认 240，校验 100–600）：开启后仅对带 `x y` 目标的 `click` / `double` / `right` / `move` 在动作执行前（先于漂移补偿）裁剪 `2×radius` 局部窗口并按最多 3 倍放大（长边 ≤ 1600 px），发一次非流式精修请求（`temperature=0`、`max_tokens=32`、`enable_thinking=false`、独立 `refineEBNF` 只允许 `keep` 或两个整数），通用文案写在 `CoordinateRefiner.swift` 不修改 `PromptBuilder.stepRules`；解析 `keep` 或原图坐标并 clamp，4 s 超时/请求失败/解析失败静默回退原坐标，日志 `emit("coordinate_refinement: 旧 -> 新 | keep | skip <reason>")`，执行/历史/`actions` 用精修后动作行；`drag` / `scroll` / `point` / 元素寻址与语义动作不处理；§3 目录与模块表、§4.3、§5、§5.1、§6、§10、§11、§13、§15 同步；新增 `CoordinateRefinerChecks.swift` 并在 `main.swift` 注册，自检 988 → 1150 项 | 模型在像素坐标类动作上落点偏差明显，主截图分辨率和网格不足以保证精确；需要框架级、与具体任务无关的局部放大二次确认能力，默认关闭保持旧行为 |
| 2026-12-29 | 坐标精修扩展到 `drag`：新增 `CoordinateRefiner.refinableDragEndpoints` / `replacingDragEndpoints`，`loop.coordinate_refinement=true` 时对像素坐标 `drag`（含多点 `drag x1 y1 x2 y2 x3 y3 ...`）的起点与终点分别裁剪并各发 1 次并行非流式 `complete`（各自 4 s 超时，总墙钟约一个期限），`via` 中间点保持原样，成功修正的端点才替换、其余独立回退原坐标；日志按 `drag start` / `drag end` 标签分别 `emit("coordinate_refinement: drag start|drag end <旧> -> <新> | keep | skip <reason>")`；`click` / `double` / `right` / `move` 单次行为与日志格式不变，`scroll` / `point` / 元素寻址 / 语义动作仍不处理；§3、§4.3、§5.1、§6、§10、§11、§13、§15 同步；`CoordinateRefinerChecks` 补充 drag 端点选取/替换、双端点精修、多点 `drag`、keep/解析失败/请求失败回退与 clamp 断言，自检 1150 → 1194 项 | 回测发现 `drag` 类动作（含曲线绘制）完全未触发精修，需把框架级像素坐标二次确认能力覆盖到拖拽首末点，默认关闭时行为保持不变 |
| 2026-12-29 | §4.2 / §7.4 / §14：AX 元素表新增应用菜单栏提取（根节点 `kAXMenuBarAttribute` 的 `AXMenuBarItem` 及已展开菜单的 `AXMenuItem`）；菜单栏项与已展开菜单项追加在所有窗口元素之后（`windowIndex` 排在窗口之后，只在窗口控件未占满 `ax.max_elements` 时使用剩余配额），`label` 取 `AXTitle` 截断 64 字符、空标题分隔符跳过，已展开菜单沿 `AXMenu → AXMenuItem` 最多下探 6 层并受 `ax.max_nodes` / `ax.budget_ms` 约束，坐标走 `frame.mapping.toShot`；`ElementCompaction.preference` 把 `menubaritem` 与 `menuitem` 列为最具体控件，纯逻辑抽为 `MenuBarElements` 与 `ElementReadingOrder`；`noControls` 缓存仍只按窗口元素计数与判定；§13 自检 988 → 1025 项（合并 #13 提示词规则后）；§14 移除菜单栏未进元素表的未决项 | 元素表此前只有窗口工具栏控件，模型无法用元素编号操作菜单栏与展开菜单，只能盲点屏幕顶部坐标导致菜单类任务失败 |
| 2026-12-29 | §4.3 system 规则新增终端单行命令与真实路径确认、`say` 不等于界面或文件产出、长字体/选项面板用键盘或搜索定位、连续无变化或空响应自纠错等通用约束；`PromptChecks` 补 16 项短语断言并保持 case 禁用词覆盖；§13 自检 988 → 1004 项 | 失败会话复盘：模型在终端反复使用臆测路径与带换行的长命令、连续多步重复点击无变化、只输出 `say` 记录结果而未实际生成目标文件、长字体列表面板反复滚动盲点并出现空响应；新增完全通用的应用级规则以提升稳健性 |
| 2026-12-29 | §4.2 / §13：菜单栏提取改为先于窗口遍历执行，使用独立时间预算 100 ms 与节点上限 `min(ax.max_nodes, 400)`，不再复用窗口遍历的 elapsed 与剩余节点预算；菜单栏行仍追加在所有窗口元素之后、只占窗口控件之后的剩余 `ax.max_elements` 配额，`noControls` 判定仍只按窗口元素；`MenuBarElements` 新增 `budgetMS` / `maxNodes` / `nodeBudget(configuredMaxNodes:)` / `deadline(nowNanos:)` 纯函数；§13 自检 1231 → 1237 项 | TextEdit 字体面板等多窗口场景下窗口遍历耗时超过 `ax.budget_ms` 或用尽剩余节点预算，`collectMenuBar` 直接返回空，元素表 0 个 `menubaritem` 导致 export-pdf 等菜单任务失败 |
| 2027-01-01 | 通用 `done` 守卫加固：`DoneGuard.negativeConclusion(in:)` 新增仅在缺少成功标记时判负的结算语境词（中文 `游戏结束` / `游戏已结束` / `游戏已经结束` / `本局结束` / `本局已结束` / `本局已经结束` / `本回合结束` / `本回合已结束` / `本回合已经结束` / `本轮结束` / `本轮已结束` / `本轮已经结束` / `结算`，英文 `game over` / `game ended`）与未满分指标检测（`正确率` / `准确率` / `得分` a/b 且 a<b，英文 `accuracy` / `score` / `scored` a/b 且 a<b），成功标记补充 `已通关` / `结算成功`；新增 `DoneGuard.requiresSuccessEvidence(in:)` 判定指标/结算型 `done` 缺少成功标记，`Loop` 对该类 `done` 即使 `loop.verify_before_done=false` 也发 verify（`emit("done guard: metric done requires explicit verify")`），仅 `ok` 通过，`reject` / `unknown` / 无结论 / 请求异常按 `FAILED: verify_failed` 与 `验证驳回：结果指标缺少明确成功证据…` 驳回并计入 `blockedDones`；`verifyTemplate` 补规则：即使任务只要求看到结算或结果画面就停下，画面显示未过关、失败、未达标或结果指标（如得分、正确率）明显未达任务要求也必须 `reject`，`ok` 必须引用截图或动作记录中的明确完成证据，证据不足输出 `unknown`；§2.2 / §3 / §4.3 / §4.7 / §6 / §11 / §13 同步；`PromptChecks` / `LoopChecks` 补断言，自检 1237 → 1289 项 | arenabench `arena-a1-cups-l1` `falseDone=1`：模型 `done` 文本「游戏已结束，结算画面显示：得分 45/300，正确率 1/5，最高关 L1，选择中位用时 8.13 秒，指针跟踪 0%。5 轮已全部完成。」既没有连写「游戏结束」也没有未过关字样，`DoneGuard` 未拦下且 verify 判 `ok`；需通用结算语境/未满分指标检测、指标型 `done` 强制明确成功证据及更明确的校验提示词；未做真实驱动验证 |
| 2027-01-01 | 修复得分指标误伤：`DoneGuard` 的未满分指标与 `requiresSuccessEvidence` 不再包含 `得分` / `score` / `scored` a/b（b 为满分或加分上限，不单独判负、不触发强制 verify），仅保留 `正确率` / `准确率` a/b（a<b）与英文 `accuracy` a/b（a<b）判负，正确率/结算语境型 `done` 仍要求严格 verify；`verifyTemplate` 改为任务要求达成的结果指标（如正确率）明显未达任务要求时必须 `reject`，仅展示得分 a/b（b 为满分或加分上限、任务未要求达到该分值）不能单独判为未完成，画面有达成证据时可 `ok`；§4.3 / §6 / §11 / §13 同步；`PromptChecks` / `LoopChecks` 更新断言与 Loop 用例（`已到达终点，得分 702/1000` 放行、`已过关，得分 702/1000` 放行、`正确率 1/5` 拦截、`正确率 5/5` 强制严格 verify），自检 1289 → 1307 项 | arenabench 回测 penguin 已到达冰屋且 verify 返回 `ok`，却因文本含「得分 702/1000」被 `DoneGuard` 连续拒绝两次，模型改报 `outcome=failed`；得分分母是满分/加分上限而非通关门槛，仅凭得分 a/b 不能否决带完成证据的 `done`；未做真实驱动验证 |
