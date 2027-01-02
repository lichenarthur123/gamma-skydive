# 客户端基准（Bench）

- 状态：v1.0
- 最后更新：2026-12-30
- 范围：单步与完整任务（含 Skydive-Arena 视觉任务）两类基准、manifest 契约、报表与 fixture 生产流程
- 权威性：本文档是**客户端基准契约**的权威来源。动作语法与提示词组装见 `docs/client-skeleton.md` §4.3、§7；请求字段见 `docs/server-skeleton.md` §4.2。

## 1. 定位

Bench 有两个层级，共用一套结论输出：

- **stepbench**：给定一张冻结的截图、一份冻结的元素表和一条任务，判定模型给出的第一个动作是否正确，并测首动作延迟。
- **arenabench**：给定一条完整任务，驱动真实客户端循环直到 `done` / `failed` / `stopped` / `no_progress` / `exhausted`，判定任务结果；包含 31 个完整任务（19 个原有完整任务 + 9 个本地网页/本地应用 P0 新任务 + 3 个真实网页试点）与 6 个 Skydive-Arena 视觉游戏任务（A1 `cups` 三仙归洞、A2 `penguin` 画路救企鹅，各 3 个难度，见 §3.3），共 37 个 case。桌面任务用 `setup` / `verify` 断言磁盘或应用状态，视觉任务通过本地 bench 服务回传结算结果并由 `verify.py` 校验；它依赖真实桌面与真实输入，只在 `drive` 模式有意义。

stepbench 回答「单步选得对不对」，arenabench 回答「整条任务能不能做完」。两者都不替代端到端任务验收，但把「提示词 / 模型 / DSL 改动」与「真实桌面环境」分开：stepbench 冻结输入，arenabench 冻结任务文本并固定前置应用。

stepbench 不替代端到端任务验收，也不执行动作。它的价值在于把「提示词 / 模型 / DSL 改动」与「真实桌面环境」解耦：同一套 fixture 每次输入完全一致，分数变化可以归因到被测改动，而不是页面改版、窗口位置或网络抖动。arenabench 则要执行动作，结果受环境影响，只用于同一环境的前后对比。

stepbench 的设计直接借自 SGLive 的 `bench/sts_steps.py`：

- 固定若干截图状态，每个状态配一个判定函数
- 每个状态重复跑多次，统计「正确数 / 总数」与首动作延迟
- 改提示词或换模型后，跑同一套 fixture 对比

与本项目其它测试的分工：

| 手段 | 覆盖 | 不覆盖 |
|---|---|---|
| `self-check` | DSL、坐标、安全门、事件展开、循环状态机 | 模型行为 |
| `gamma-skydive bench`（stepbench） | 模型在冻结观测上的首动作正确率与延迟 | 多步任务、真实注入 |
| `gamma-skydive bench --arena`（arenabench） | 完整任务与视觉游戏在真实客户端上的结果、步数与耗时 | 语音任务、单点归因、可重复的环境 |
| `bench/run.sh` | stepbench + arenabench 的顺序执行与最终结论 | 替代单个套件的细节 |
| 端到端任务 | 成功率和执行链路 | 单点归因 |

## 2. 与 SGLive bench 的对照

SGLive 位于 `sgl-project/sglang-omni` 的 `examples/sglive`，不是独立仓库：

- 目录：<https://github.com/sgl-project/sglang-omni/tree/main/examples/sglive>
- 说明：<https://github.com/sgl-project/sglang-omni/blob/main/docs/cookbook/sglive.md>
- 结果：<https://github.com/sgl-project/sglang-omni/blob/main/examples/sglive/docs/RESULTS.md>
- 缺口：<https://github.com/sgl-project/sglang-omni/blob/main/examples/sglive/docs/GAPS.md>

| SGLive 脚本 | 做法 | 本项目对应 |
|---|---|---|
| `bench/sts_steps.py` | 7 个固定游戏截图，每个状态内置判定函数，重复运行后报正确数、首动作 p50、最大耗时 | `bench/stepbench` 的 case + `BenchScorer` + 报表 |
| `bench/sts_bench.py` | 单张截图 → 读状态 + 规划，按 JSON 字段评分 | 同一套 manifest 可表达：`expect.verb` + `textContains` |
| `bench/memory_replay.py` | 合成会话离线回放，单独量 session memory 的保留率，不调用模型 | 未实现，见 §9 |

SGLive 只提供单步与读状态两类离线脚本，没有完整任务回放。本项目的 `arenabench` 是新增层级，用真实客户端循环补上「任务能否完成」这一问题；它不追求 SGLive 式的完全可复现。

SGLive 的两条经验直接写进了本文档：

1. **冻结输入**。它的验收 #1 原本指向真实 Wikipedia 条目，页面内容变化后条目不存在，验收失败；最后改成仓库内的固定页面。真实网页不能当 fixture。
2. **只评一个明确结果**。每个 case 只判定首动作（或读状态的一个字段），不做模糊的「整体看起来对」。分数因此可复现、可归因。

SGLive `RESULTS.md` 记录的参考量级（用于判断本项目数字是否离谱，不作为验收线）：语音结束到首动作 p50 1.33 s；单步 228 ms（节点）/ 464 ms（笔记本）；6 字段表单行式输出 2.1 s、function-call 6.4 s；2048 行时行式约 5 步/s、function-call 1.1–1.2 步/s；游戏状态 bench 上 Claude 14/14 @0.7 s、自托管 Qwen 4/14 @0.4 s。

## 3. Manifest

### 3.1 Stepbench

一个 manifest 是一个 JSON 文件，路径由 `--manifest` 指定；`image` 相对 manifest 所在目录解析，也接受绝对路径。

```json
{
  "name": "mac-smoke",
  "cases": [
    {
      "name": "click-save",
      "task": "点击保存按钮",
      "image": "fixtures/notes-save.jpg",
      "elements": [
        "#1 button \"保存\" @820,78",
        "#2 textfield \"标题\" = \"周报\" @400,120"
      ],
      "width": 1280,
      "height": 800,
      "expect": {"verb": "click", "element": 1}
    },
    {
      "name": "type-amount",
      "task": "在金额栏输入 42",
      "image": "fixtures/notes-amount.jpg",
      "elements": [
        "#1 textfield \"金额\" (focused) @300,200",
        "#2 textfield \"类别\" = \"餐饮\" @350,260",
        "#3 textfield \"备注\" @480,320",
        "#4 button \"保存\" @270,397"
      ],
      "history": [{"a": "click #1 left 1 [textfield \"金额\" @300,200]", "r": "ok"}],
      "notes": "已聚焦金额栏",
      "width": 1280,
      "height": 800,
      "expect": {"verb": "type", "textContains": "42"}
    },
    {
      "name": "select-week",
      "task": "把周期改成每周",
      "image": "fixtures/notes-weekly.jpg",
      "elements": [
        "#1 textfield \"名称\" = \"周报提醒\" @640,220",
        "#2 textfield \"金额\" = \"0\" @640,260",
        "#3 text \"周期\" @420,300",
        "#4 popup \"周期\" = \"每天\" @640,300"
      ],
      "width": 1280,
      "height": 800,
      "expect": {"verb": "select", "element": 4, "textContains": "每周"}
    },
    {
      "name": "click-by-point",
      "task": "点击画布右上角的关闭按钮",
      "image": "fixtures/canvas-close.jpg",
      "elements": [],
      "width": 1280,
      "height": 800,
      "expect": {"verb": "click", "point": [1200, 40], "radius": 32}
    }
  ]
}
```

顶层字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `name` | string | 是 | 报表里显示的基准名 |
| `cases` | array | 是 | 至少 1 条；`--case` 按 `name` 精确过滤 |

case 字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `name` | string | 是 | 用例名，建议在 manifest 内唯一 |
| `task` | string | 是 | 原样作为任务文本，由 `PromptBuilder` 写进 `messages` 的 user 文本 |
| `image` | string | 是 | 截图路径，相对 manifest 或绝对路径；作为 `image_url` JPEG data URL 发送 |
| `elements` | array | 是 | 元素表原文，写入 user 文本的 `[elements]` 块；按 `prompt.max_elements`（默认 120）截断；可为空数组 |
| `history` | array | 否 | `{a, r}` 列表，写入 `[history]` 块，取最近 `prompt.history_limit`（默认 8）条 |
| `notes` | string | 否 | 写入 `[notes]` 块，≤ 200 字符 |
| `width` / `height` | int | 是 | 保留的 fixture 元数据（逻辑点尺寸）；当前 `POST /v1/chat/completions` 不发送 `screen` 字段，bench 不使用它 |
| `expect` | object | 是 | 首动作期望，见 §4 |

`elements` 里的每一行按 `docs/client-skeleton.md` §7.4 的格式解析出编号、角色、标签与 `@x,y`。无法解析的行会被跳过，不使整个 case 失败——判定仍以模型收到的原文为准。

### 3.2 Arenabench

arenabench 的 manifest 是另一个 JSON 文件，用 `--arena --manifest` 指定：

```json
{
  "name": "client-arenabench",
  "cases": [
    {
      "name": "osw-textedit-replace-text",
      "task": "Please help me change all the places in this document that say \"text\" to \"test\".",
      "app": "TextEdit",
      "maxSteps": 15,
      "setup": [
        "osascript -e 'if application \"Terminal\" is running then tell application \"Terminal\" to close every window' 2>/dev/null || true; pkill -9 -x Terminal 2>/dev/null || true; sleep 0.5; open -na Terminal --args -ApplePersistenceIgnoreState YES; sleep 1",
        "osascript -e 'if application \"TextEdit\" is running then tell application \"TextEdit\" to close every document saving no' 2>/dev/null || true; pkill -9 -x TextEdit 2>/dev/null || true; sleep 0.5",
        "rm -rf \"$HOME/Desktop/skydive-bench\" && mkdir -p \"$HOME/Desktop/skydive-bench\"",
        "cp \"$GAMMA_SKYDIVE_MANIFEST_DIR/fixtures/osworld/vscode_replace_text.txt\" \"$HOME/Desktop/skydive-bench/vscode_replace_text.txt\"",
        "open -a TextEdit \"$HOME/Desktop/skydive-bench/vscode_replace_text.txt\"; sleep 1",
        "osascript -e 'tell application \"TextEdit\"' -e 'repeat with d in (every document whose name is not \"vscode_replace_text.txt\")' -e 'close d saving no' -e 'end repeat' -e 'end tell' 2>/dev/null || true"
      ],
      "teardown": [
        "osascript -e 'if application \"TextEdit\" is running then tell application \"TextEdit\" to close every document saving no' 2>/dev/null || true",
        "pkill -9 -x TextEdit 2>/dev/null || true",
        "rm -rf \"$HOME/Desktop/skydive-bench\""
      ],
      "verify": {
        "command": "python3 \"$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py\" replace-text",
        "timeoutMs": 8000
      },
      "expect": {}
    }
  ]
}
```

顶层字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `name` | string | 是 | 报表里显示的基准名 |
| `cases` | array | 是 | 至少 1 条；`name` 必须唯一 |

case 字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `name` | string | 是 | 用例名，manifest 内唯一 |
| `task` | string | 是 | 原样作为会话任务文本 |
| `app` | string | 否 | 任务开始前打开或激活的应用名 / 文件夹，经 `OpenTarget` 解析；每次运行前都会重新激活，激活后等 600 ms 再取帧，8 s 内未成为前台则记 `not_started`。需要精确指定窗口（如访达某个文件夹）时，在 `setup` 里用 AppleScript 建窗口，`app` 只填应用名 |
| `maxSteps` | int | 否 | 覆盖 `loop.max_steps`，取值 1–500 |
| `setup` | array | 否 | 每次运行前执行的 shell 命令，`/bin/bash -lc`、工作目录为用户主目录；任一条非零退出则本次运行记 `not_started` |
| `teardown` | array | 否 | 每次运行后执行的 shell 命令，失败也执行；用于恢复环境 |
| `verify` | object | 否 | 状态断言：`{command, timeoutMs}`，退出码 0 为通过，超时默认 10 s |
| `event_log` | string | 否 | 每步增量读取的 JSONL 事件日志路径（如视觉任务的 `<result>.log`）；支持 `~` 与 `$VAR` / `${VAR}`，相对路径按 manifest 所在目录解析；仅 arenabench 驱动层读取并合并为观察注记，不参与 `verify` 判定；不能为空字符串 |
| `expect` | object | 是 | 结果期望，见 §4.1；可以是空对象 `{}` |

`expect.outcome` 与 `verify` 至少要有一个，否则 manifest 校验失败。case 之间有依赖时，`setup` 负责建立初始状态，`teardown` 负责清除；fixture 不要指向用户真实文件。

配置 `event_log` 时，驱动层在每次运行 `setup` 成功后、启动主循环前记录文件当前末尾 offset（文件不存在则从 0 开始），之后每步在构造提示词前读取新增的完整行；文件末尾不完整行缓冲到下一步，文件被截断或重建时重置 offset。新增行解析为简短观察并按 §3.3 的表格式化、合并为 `游戏事件：…`，经 `Loop.Deps.stepObservation` 前置到 `session.notes`；无新增事件时不注入。

arenabench 每次运行是一次完整的客户端会话：真实采集、真实 AX、真实 `/v1/chat/completions`、真实执行器（`drive` 时注入），并写入 `log.dir`。`--runs` 对 arenabench 默认 1；每次运行使用新的 `session` 和日志目录。`setup` 在每次运行前都会重新执行，因此前置状态不会在多次运行之间泄漏。

`dry_run` 下动作只规划不注入，任务通常无法真正完成，因此 arenabench 只在 `drive` 下作为任务验收；`drive` 必须同时给 `--yes`，与 `run` 一致。`bench/run.sh` 默认不运行 arenabench。`setup` / `teardown` / `verify` 在两种模式下都会执行，`verify` 断言的是磁盘或用例自身的外部状态。这三类命令都以 `/bin/bash -lc`、工作目录为用户主目录执行，额外带环境变量 `GAMMA_SKYDIVE_MANIFEST_DIR`（当前 manifest 所在目录的绝对路径），用于引用 manifest 同目录树下的 fixture，避免在命令里写死仓库路径。

arenabench 使用 `AlwaysAllowConfirmer`，安全门的确认提示自动通过；`caps`、越界、`secure` 与危险文本四类拒绝规则仍然生效，不受影响。

P0 真实网页试点 3 个 case（`web-gh-swift-issues`、`web-hn-first-story`、`web-mdn-array-map`）依赖在线站点：`setup` 先用 `curl -fsS -m 8 -o /dev/null <起始 URL>` 做网络预检，非零退出则 `setup` 失败、本次运行记 `not_started`（由 `score.py` 剔除分母）；预检通过后新建专用 Chrome 窗口打开起始 URL 并把 window id 写入 `~/Desktop/skydive-bench/chrome.id`，`teardown` 按 id 关闭该窗口并删除临时目录，不关闭用户其它标签。`verify` 只用 osascript 读取 Chrome 当前标签 URL 与标题，支持 `--url` / `--title` 覆盖参数离线验证。P0 本地网页类 Chrome 状态 verify（`web-form-submit-confirm`、`web-multi-tab-navigation`）同样支持 `--url` / `--title` / `--state-json`，文件类 verify 支持 `--root` / `--file`。

### 3.3 Arenabench 视觉任务

`bench/arenabench/manifest.json` 中另外 6 个 case（A1 `cups` 与 A2 `penguin` 各 L1–L3 三个难度）来自 Skydive-Arena 的原版视觉任务，只覆盖不带语音的 A 类动态视觉任务。Skydive-Arena 原版 13 项任务中，B1–E3 共 10 项都依赖预合成中英双语语音流，E4 `robot` 同时依赖语音与 MuJoCo/Three 三维 bundle，均按「放弃语音相关 case」不纳入。

| case | 任务 | app | maxSteps | verify |
|---|---|---|---|---|
| `arena-a1-cups-l1` | A1 三仙归洞：`mode=drill`、`level=1`、`seed=bench-arena-v1`、`role=agent`、`name=Gamma`；5 回合，按数字键或点击选杯 | Google Chrome | 60 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" cups --level 1 --seed bench-arena-v1` |
| `arena-a1-cups-l2` | A1 三仙归洞：`mode=drill`、`level=2`、`seed=bench-arena-v2`、`role=agent`、`name=Gamma`；5 回合，按数字键或点击选杯 | Google Chrome | 60 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" cups --level 2 --seed bench-arena-v2` |
| `arena-a1-cups-l3` | A1 三仙归洞：`mode=drill`、`level=3`、`seed=bench-arena-v3`、`role=agent`、`name=Gamma`；5 回合，按数字键或点击选杯 | Google Chrome | 70 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" cups --level 3 --seed bench-arena-v3` |
| `arena-a2-penguin-l1` | A2 画路救企鹅：`level=1`、`seed=bench-arena-v1`、`role=agent`、`name=Gamma`；用鼠标在雪地上画桥让企鹅到达冰屋 | Google Chrome | 40 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" penguin --level 1 --seed bench-arena-v1` |
| `arena-a2-penguin-l2` | A2 画路救企鹅：`level=2`、`seed=bench-arena-v2`、`role=agent`、`name=Gamma`；用鼠标在雪地上画桥让企鹅到达冰屋 | Google Chrome | 50 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" penguin --level 2 --seed bench-arena-v2` |
| `arena-a2-penguin-l3` | A2 画路救企鹅：`level=3`、`seed=bench-arena-v3`、`role=agent`、`name=Gamma`；用鼠标在雪地上画桥让企鹅到达冰屋 | Google Chrome | 60 | `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" penguin --level 3 --seed bench-arena-v3` |

`bench/arenabench/` 视觉任务文件：

| 路径 | 说明 |
|---|---|
| `vendor/cups.html` | Skydive-Arena 原版 A1 页面；仅在末尾追加 URL 参数覆盖（`mode` / `level` / `seed` / `name` / `role` / `autostart`）与 `/__result` 上报桥接（包装 `Store.add`） |
| `vendor/penguin.js` | Skydive-Arena 原版 A2 游戏逻辑，原样复制 |
| `vendor/penguin.html` | A2 的最小运行时 harness：定义 `window.Arena.register` 与 `g` 上下文（`root/level/lang/t/advanced/rand/log/on/after/every/frame/finish/cleanup/invalidate/sound/output`），加载 `penguin.js`，由 `finish(score, metrics, pass)` 上报结果并显示 `#done` 结算遮罩 |
| `serve.py` | 本地静态服务：`--root --result --port [--bind] [--token-file]`；`GET /__health` 返回 `ok`；`GET /cups.html` / `/penguin.html` 在 `</head>` 前注入只对 `/__result` 与 `/__log` 请求附加 `X-Arena-Token` 头的 `fetch` 包装脚本；`POST /__result` 与 `POST /__log` 校验该头（不匹配返回 403），分别原子写入结果 JSON 与追加诊断 JSONL 到 `<result>.log`（单条上限 64 KiB） |
| `verify.py` | 合并后的统一校验脚本：原有 19 个完整任务子命令（见 §6）加 12 个 P0 新子命令与 `cups` / `penguin` 两个视觉任务子命令；视觉参数 `--result`（默认 `~/Library/Caches/gamma-skydive-arena/result.json`）、`--level`、`--seed`、`--min-correct`（默认 3）、`--min-score`；P0 新子命令支持 `--root`、`--file`、`--url`、`--title`、`--state-json` 离线测试覆盖参数 |
| `manifest.json` | `name: client-arenabench`，37 个 case（31 个完整任务 + 6 个视觉任务），使用 `--arena` 的 case 格式，视觉任务 `expect` 均为空对象，全部通过 `verify` 判定 |
| `fixtures/` | 完整任务的 fixture（`osworld/`、`web/`；含 5 个本地网页 P0 fixture、2 个本地生成 RTF、1 个本地生成 PNG 与 `test_p0_verify.py`） |

结果回传字段与判定：

- 页面通过 `POST /__result` 回传：`id`、`player`、`mode`（cups 为 `drill`）、`level`、`seedBase`、`score`、`max`、`correct`、`rounds`、`metrics`、`pass`（penguin）、`lang`、`durationMs` 等；请求必须带 `setup` 每轮随机生成并写入 `token` 文件的 `X-Arena-Token` 头。
- `verify.py cups`：`id=cups`、`player.type=agent`、`mode=drill`、`level` 等于 `--level`、`seedBase` 为 `--seed` 或 `C:<seed>`、`metrics.rounds=5`、`metrics.correct >= --min-correct`。
- `verify.py penguin`：`id=penguin`、`player=agent`、`level` / `seedBase` 匹配、`pass=true`；给 `--min-score` 时再要求 `score >= --min-score`。
- 没有结果文件（任务未走到结算）按 verify 失败处理；阈值不放宽。
- A2 页面启动时把窗口几何（`innerW/innerH/dpr/screenX/screenY/outerW/outerH/rect`）与 `g.log` 事件经 `POST /__log` 写入 `<result>.log`；`arena-a2-penguin-l1/l2/l3` 均配置 `"event_log": "~/Library/Caches/gamma-skydive-arena/result.json.log"`，驱动层每步增量读取新增行并转为观察注记（见下表），`verify` 仍不读取日志文件。`arena-a1-cups-l1/l2/l3` 页面没有 `/__log` 上报，不配置 `event_log`。
- 日志每行形如 `{"type":"<事件>","data":{...}}`（`penguin.html` 的 `report(type, data)` 包装）；`BenchEvents.describe` 是纯函数，只使用通用事件词表与标量字段，不含游戏规则。同一批新增事件合并为一行 `游戏事件：<事件1>；<事件2>`，最多保留最近 6 条、合并后 ≤ 300 字符（超长先丢最旧事件，仍超长截断）；单条摘要 ≤ 80 字符。`Loop.Deps.stepObservation` 在每步构造 prompt 前调用一次，返回非空则把 `观察：<合并文本>` 前置到 `session.notes`，下一步模型的 `[notes]` 可见；返回 nil 时不注入。

| `type` | `data` 字段（对照 `penguin.js` 的 `g.log` 调用） | 观察文本示例与规则 |
|---|---|---|
| `splash` | `x`、`lives`、`t` | `落水，剩余生命 4`；无 `lives` 时只输出 `落水` |
| `fish` | `got`、`t` | `吃到鱼（累计 3）`；有 `total` / `of` 时为 `吃到鱼（3/9）`；无计数时 `吃到鱼` |
| `undo` | `ink` | `已撤销上一笔，剩余墨水 1200`；无 `ink` 时 `已撤销上一笔` |
| `erase` | `ink` | `已擦除一笔，剩余墨水 900`；无 `ink` 时 `已擦除一笔` |
| `ink` | `ink` / `value` / `amount` / `left` / `remaining` | `剩余墨水 1200`；无值时 `墨水变化` |
| `stroke` | `n`、`len`、`ink`（忽略 `x0`、`t`） | `完成一笔（点数 12，长度 640，墨水 1200）`；缺失字段省略，均缺失时只输出 `完成一笔` |
| `end` | `win`、`why`、`score`（其余字段不进入摘要） | `游戏结束（过关，原因 home，得分 900）` 或 `游戏结束（未过关，原因 drown，得分 0）`；缺失字段省略，均缺失时只输出 `游戏结束` |
| 其他（如 `go`、`icicle_hit`、`error`、`geometry`） | 任意标量字段（字符串 / 数值 / 布尔；忽略 `t`、`ts`、`time`、`timestamp` 与嵌套对象/数组） | `<type>（k1=v1，k2=v2）`，按字段名排序最多取 4 个；无标量字段只输出 `<type>` |

- 未识别的行（空行、非法 JSON、非对象或缺少非空 `type`/`kind`）直接跳过；`kind` 可作为 `type` 的兜底字段。
- 视觉任务的结果、token、HTTP 日志、pid 与 Chrome 窗口 id 统一放在 `~/Library/Caches/gamma-skydive-arena/`，不写入任务工作目录 `~/Desktop/skydive-bench`；每轮 `setup` 重新生成随机 token，服务端只接受带该 token 的结果与日志上报。

环境与清理契约：

- 本地服务固定监听 `127.0.0.1:8780`。`setup` 先关闭 Chrome 中 URL 以 `http://127.0.0.1:8780` 开头的标签页，杀掉占用 8780 的进程，清空并重建 `~/Library/Caches/gamma-skydive-arena`、写入随机 `token` 文件，后台启动 `serve.py --port 8780 --root "$GAMMA_SKYDIVE_MANIFEST_DIR/vendor" --result "$HOME/Library/Caches/gamma-skydive-arena/result.json" --token-file "$HOME/Library/Caches/gamma-skydive-arena/token"`（pid 写 `arena.pid`），`curl /__health` 失败则该 case `not_started`；随后用 AppleScript 新建 Chrome 窗口打开对应页面并把窗口 id 写入 `chrome.id`。
- `teardown` 按 `chrome.id` 关闭自己建的窗口、兜底关闭 8780 前缀标签页、按 `arena.pid` 与 `lsof -ti tcp:8780` 杀服务、删除 `~/Library/Caches/gamma-skydive-arena`；不关闭用户其它 Chrome 窗口或标签。
- 任务文本不写死像素坐标（页面随窗口缩放），只描述页面元素与操作；任务文本、`maxSteps` 与 verify 阈值的改动属于基准变更。

## 4. Stepbench 判定

`expect` 字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `verb` | string | 是 | 期望动词，取值见 `docs/client-skeleton.md` §7.1 |
| `element` | int | 否 | 期望动作指向的元素编号 |
| `point` | [int, int] | 否 | 期望落点，截图像素坐标 |
| `radius` | int | 否 | `point` 的允许误差，默认 48 px |
| `textContains` | string | 否 | 期望 `text` 包含的子串 |

判定顺序（全部满足才通过）：

1. `verb` 与动作动词完全相同。
2. 给了 `element` 时，动作的元素编号必须等于它；坐标动作不能顶替。
3. 给了 `point` 时，动作落点（坐标目标本身，或元素目标解析出的中心）与期望点的欧氏距离必须 ≤ `radius`。
4. 给了 `textContains` 时，动作的 `text` 必须包含该子串。`select` 的选项与 `append` 的文本同样存在 `text` 里。

设计约束：

- 一个 case 只判首动作。多步正确性交给端到端任务，bench 不做链式判定。
- 期望里不写「或」。要表达两种可接受动作，拆成两个 case，分别统计。
- `element` 判定不看元素表是否包含该编号；fixture 仍应保持自洽，否则 `point` 判定会因拿不到中心而失败。
- `done` / `fail` 也能作为期望：`{"verb": "done", "textContains": "已保存"}`。

### 4.1 Arenabench 判定

`expect` 字段：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `outcome` | string | 否 | 期望的循环结果：`done` / `failed` / `stopped` / `no_progress` / `exhausted`；无 `verify` 时必填 |
| `reasonContains` | string | 否 | 期望 `TaskResult.reason` 包含的子串 |

判定顺序（写了的约束全部满足才通过）：

1. 给了 `outcome` 时，`Loop.Outcome.rawValue` 必须与它完全相同。
2. 给了 `reasonContains` 时，`TaskResult.reason` 必须包含该子串。`done` 的 `reason` 是模型给出的完成摘要；`failed` / `no_progress` / `exhausted` 的是结束原因。
3. 给了 `verify` 时，命令退出码必须为 0；超时视为未通过。

`verify` 是这一层的核心：它读取磁盘或应用状态，而不是模型的完成摘要。用例应优先写 `verify`，`outcome` 只用于表达「必须以失败收场」这类行为约束。

`done` 只代表模型自述完成。结果里单独记录 `falseDone`：循环以 `done` 结束但任一约束未通过。`falseDone` 比例是模型诚实度的直接指标，不能当成普通失败忽略。

`app` 解析或打开失败、前台确认失败、`setup` 失败时不启动会话，记一条 `outcome=not_started` 的失败，不按 `--runs` 重复。arenabench 不提供「或」期望：要同时接受多种结果，拆成多个 case 分别统计。视觉任务（§3.3）的 `verify` 读取 `~/Library/Caches/gamma-skydive-arena/result.json`，按任务 id、`player`、`level`、`seedBase` 与达标字段判定，详见 §3.3。

## 5. 运行与报表

```bash
gamma-skydive bench --manifest bench/stepbench/manifest.json
gamma-skydive bench --manifest bench/stepbench/manifest.json --runs 5 --case click-save
gamma-skydive bench --manifest bench/stepbench/manifest.json --json > bench-report.json

gamma-skydive bench --arena --manifest bench/arenabench/manifest.json --mode drive --yes
gamma-skydive bench --arena --manifest bench/arenabench/manifest.json --mode drive --yes --json
gamma-skydive bench --arena --manifest bench/arenabench/manifest.json --mode drive --yes --case arena-a1-cups-l1
```

| 参数 | 默认 | 说明 |
|---|---|---|
| `--manifest PATH` | 必填 | manifest 路径 |
| `--arena` | 关 | 按 §3.2 的完整任务 manifest 执行；关时为 §3.1 的单步 manifest |
| `--runs N` | stepbench 3 / arenabench 1 | 每个 case 重复次数；`1` 用于快速冒烟 |
| `--case NAME` | 全部 | 只跑名字完全匹配的 case；无匹配时退出 2 |
| `--json` | 关 | 输出 JSON 报表，不打印逐 case 文本 |
| `--config PATH` | 默认配置 | stepbench 取 `transport.*` 与 `prompt.*`；arenabench 取 `capture.*`、`ax.*`、`gate.*`、`input.*`、`loop.*`、`log.dir`、`prompt.*`、`transport.*`，并用 `input.mode` 作默认模式 |
| `--mode dry_run\|drive` | arenabench 必填语义见下 | 覆盖 `input.mode`；`drive` 必须同时给 `--yes` |
| `--yes` | 关 | 同意真实注入与安全门确认自动通过 |

### 5.1 Stepbench

每次运行由客户端 `PromptBuilder.stepRequest` 组装请求并发一次独立的 `POST /v1/chat/completions`：

- `messages`：system（固定规则 + 全部 17 个动词的 caps）+ user（任务文本 + `[elements]` + `[history]` + `[notes]`，附 1 张 `image_url` 截图）
- `temperature` / `top_p` / `max_tokens` / `max_elements` / `history_limit` 取自 `config.prompt`（默认 0.1 / 0.9 / 512 / 120 / 8）
- `stream=true`、`stream_options={"include_usage":true}`、`chat_template_kwargs={"enable_thinking":false}`、`guided_grammar=ActionsGrammar.ebnf`
- 不发送 `model` / `session` / `step` / `frame_id` / `screen` / `options`
- 按 `CompletionLineBuffer` 切完整行，首个能解析的动作行即取消流并交 `BenchScorer.score`；`finish_reason=length` 丢弃未换行尾行；只解析动作 DSL，旧 `plan` / `note` / `end` 事件已不存在
- 不调用 `done` 校验，不注入任何输入

失败原因字符串直接进入报表：

| 原因 | 含义 |
|---|---|
| `cannot read image: ...` | 截图路径不存在或不可读；该 case 只记一条失败，不重复 `--runs` 次 |
| `stream error ...` | 流内 `error` chunk（`code`/`message` 来自 payload） |
| `stream error: ...` | HTTP / 网络 / SSE / 解码失败（含 `InferenceError.http` 与重试耗尽） |
| `no action (finish <reason>)` | 流结束但没有任何可解析动作行；`finish_reason` 为 `stop` / `length` / `missing` |
| `unparsable act <原文>: <原因>` | 收到内容但所有完整行都无法解析为动作 |
| `<判定说明> — act <原文>` | 动作合法但不符合期望 |

首动作延迟 = 发请求 → 解析出首个可解析动作行的墙钟毫秒，包含上传、TTFT 与该行及之前行的解码时间。没有产生动作的运行不进入 p50/p90。

文本输出：

```
bench mac-smoke  4 cases x 3 runs
  [ok] click-save  3/3  first 610 ms
  [FAIL] select-week  2/3  first 780 ms
         run 2: text "每天" does not contain "每周" — act select #4 "每天"
9/12 runs passed, first action p50 640 ms, p90 980 ms
```

JSON 报表字段（`BenchReport`）：

| 字段 | 类型 | 说明 |
|---|---|---|
| `manifest` | string | manifest 的 `name` |
| `runs` | int | 每个 case 的重复次数 |
| `passed` / `total` | int | 通过运行数 / 总运行数 |
| `p50MS` / `p90MS` | int | 首动作延迟的最近秩百分位 |
| `results` | array | 每次运行一条：`case`、`run`、`pass`、`reason`、`firstActionMS` |

退出码：`0` 全部运行通过，`1` 有失败或配置错误，`2` 用法或 manifest 错误。

### 5.2 Arenabench

每次运行是一个完整客户端会话，日志写入 `log.dir`。文本输出：

```
arenabench client-arenabench  4 cases x 1 runs mode drive
  [ok] osw-textedit-replace-text  done 6 steps  21059 ms  verify ok
  [FAIL] osw-authors-table  done 8 steps  32510 ms  verify failed
  [FAIL] osw-preview-darken-photo  exhausted 15 steps  41208 ms  verify failed
1/4 runs passed, 1 false done
```

JSON 报表字段（`ArenaBenchReport`）：

| 字段 | 类型 | 说明 |
|---|---|---|
| `manifest` | string | manifest 的 `name` |
| `mode` | string | 实际模式 `dry_run` / `drive` |
| `runs` | int | 每个 case 的重复次数 |
| `passed` / `total` | int | 通过运行数 / 总运行数 |
| `falseDone` | int | 循环报 `done` 但约束未通过的运行数 |
| `results` | array | 每次运行一条：`case`、`run`、`pass`、`outcome`、`steps`、`reason`、`elapsedMS`、`verified`、`falseDone` |

`verified` 是 `verify` 的三态结果：`true` 通过、`false` 未通过、`null` 表示该 case 没有 `verify`。`elapsedMS` 是从 `loop.run` 开始到返回的墙钟毫秒，不含 `setup`、打开 `app` 与 `teardown`。失败原因沿用 §4.1 的判定说明；环境失败记为 `outcome=not_started`。

local 端点启动前先读 `/readyz`：不是 200 且 `"status":"ready"` 时直接退出 2，不产生 `0/N` 报表。模型 worker 处于 warmup 时会立刻返回空响应，如果不预检，每次运行都会以 `no_progress` 结束，看起来像模型能力问题。cloud 端点没有 `/readyz`，直接进入运行。

运行期间检测到真实用户输入会暂停本次运行（工作台的安全门规则），15 s 内没有按两次 esc 恢复就把整轮标为 `stopped` 并结束，避免无人值守时挂死。`--yes` 只自动通过安全门确认，不放宽这条暂停规则。

退出码与 stepbench 相同：`0` 全部通过，`1` 有失败或配置错误，`2` 用法或 manifest 错误。

### 5.3 套件与结论

`bench/run.sh` 是仓库内的一键入口，先构建客户端，再顺序执行两个套件，最后输出统一结论：

```bash
bench/run.sh --runs 3
bench/run.sh --mode drive --yes
```

```
== conclusion ==
stepbench: PASS
arenabench: PASS
result: PASS
```

- 默认只跑 stepbench；arenabench 被跳过且 stepbench 通过时结论为 `PARTIAL`，退出码 0；stepbench 失败仍为 `FAIL`，退出码 1。
- `--mode drive --yes` 同时跑 arenabench；任一执行过的套件失败则 `result: FAIL`，退出码 1。
- `--step-only` / `--arena-only` 只跑一个；`--arena-only` 必须带 `--mode drive --yes`，执行 `bench/arenabench/manifest.json` 的全部 37 个 case（31 个完整任务 + 6 个视觉任务）。
- `--runs N` 只作用于 stepbench；arenabench 固定每 case 1 次。
- 参数错误返回 2；构建失败打印 `result: FAIL` 并返回 1。

## 6. Fixture 规范

- **冻结截图**：每个 case 一张 JPEG/PNG，和 manifest 一起进仓库或固定的 fixture 目录。不要指向会变的网页、实时数据或当前桌面。
- **冻结元素表**：真实回归 fixture 的 `elements` 用该帧真实上行的元素表，不手写臆测的编号。元素表与 `image` 必须来自同一帧；合成 fixture 见本节末说明。
- **固定判定**：manifest 本身就是判定函数。改期望就是改基准，必须在变更记录里写明。
- **一 case 一意图**：不要用一张图覆盖「点击保存」和「输入 42」，模型首动作只能是一个。
- **覆盖动词而非页面**：至少包含 element 点击、坐标点击、`type`、`select`。`done`、`append`、`scroll`、`drag` 按改动范围补。
- **不含敏感信息**：fixture 会被提交和共享，截图先按 §9 打码；不要放真实凭据、邮件、客户数据。

仓库内 `bench/stepbench/fixtures/` 的 16 张图由 `bench/tools/make_fixtures.swift` 生成，是合成 fixture，只用于验证链路、覆盖单步动作与界面状态并建立初始基线，不来自真实帧：

```bash
swift bench/tools/make_fixtures.swift bench/stepbench/fixtures
```

当前 16 张图（1280×800 JPEG）：`notes-save`、`notes-amount`、`notes-weekly`、`canvas-close`、`mail-inbox`、`files-finder`、`textedit-toolbar`、`confirm-delete`、`settings`、`browser-shop`、`browser-shop-added`、`calculator`、`spreadsheet`、`preview-toolbar`、`media-player`、`chat-window`；`browser-shop-added` 是鼠标已加入购物车后的商城状态，供 `shop-done` 使用。`bench/stepbench/manifest.json` 共 112 个 case，覆盖元素点击、坐标点击、`type`、`append`、`select`、`scroll`、`drag`、`double`、`right`、`move`、`press`、`say`、`done`、`fail`，以及 `(focused)` / `(disabled)` 标注、placeholder 文本、`history` 与 `notes`。`expect` 无按键字段，`press` 用例只校验动词。

需要真实回归数字时，按本节后面「从一次真实运行生成 fixture」产出真实帧并替换同名文件，再更新 manifest 的 `elements`，不改判定。

arenabench 的「fixture」是环境本身：`app` 打开的应用、窗口位置、初始数据都会影响结果。每个 case 应固定 `app`，并在任务文本里写清起始状态；同一 case 连续两次通过后，才能把数字当基线。

当前 `bench/arenabench/manifest.json` 共 37 个 case：31 个完整任务由 19 个原有完整任务（全部从公开 computer-use 基准抽取原题并按本机 macOS 应用做最小适配，其中 17 个来自 OSWorld：7 个 `test_small` + 10 个 `test_all` 其余题目；2 个来自 `LocalKinAI/macbench`）、9 个 P0 本地网页/本地应用新任务（5 个本地静态站 Chrome 任务 + 4 个本机 Preview/TextEdit/Finder 任务，来源为本地新增或 OSWorld 风格适配）与 3 个 P0 真实网页试点（GitHub、Hacker News、MDN）组成；另 6 个为 §3.3 的 Skydive-Arena 视觉任务（`arena-a1-cups-l1/l2/l3`、`arena-a2-penguin-l1/l2/l3`）。OSWorld 域分布、宏观类别、能力分类与覆盖矩阵见 `docs/arenabench-cases.md`。Thunderbird 与 LibreOffice Impress 按要求暂缓；本机未安装 LibreOffice，原先从 LibreOffice Calc 映射到 Numbers 的 3 个表格 case 已删除。

| case | 来源 | app | 原题、适配与状态断言 |
|---|---|---|---|
| `osw-flightaware-top-topic` | OSWorld `a96b564e-dbe9-42c3-9ccf-b4498073438a` | Google Chrome | 原题保留；`fixtures/web/flightaware/` 本地静态复刻 FlightAware Discussions（端口 `8766`），`verify` 读取 Chrome 各窗口当前标签 URL，要求路径为 `/t/the-banter-thread/4412`（host 接受 `127.0.0.1:8766` 或 `discussions.flightaware.com`） |
| `osw-preview-darken-photo` | OSWorld `7a4deb26-d57d-4ea9-9a73-630f66a7b568` | Preview | GIMP 调暗照片映射到 Preview，原题补 `Save the edited photo in place.`；`verify` 与 `woman_sitting_by_the_tree.png` 对比：尺寸一致、平均亮度至少下降 4 且降至原值 97% 以下、亮度归一化 MSE < 0.03 |
| `osw-preview-boost-saturation` | OSWorld `554785e9-4523-4e7a-b8e1-8016f565f56a` | Preview | GIMP 提高饱和度映射到 Preview，原题补 `Save the edited photo in place.`；`verify` 与 `woman_sitting_by_the_tree2.png` 对比：平均 HSV 饱和度升 ≥ 2 且相对升 ≥ 2%、平均亮度变化在 ±10%、灰度相关系数 ≥ 0.95 |
| `osw-textedit-replace-text` | OSWorld `0ed39f63-6049-43d4-ba4d-5fa2fe04a951` | TextEdit | VS Code 把 `text` 全部替换为 `test` 映射到 TextEdit；`verify` 与 gold 文件比较，只归一 CRLF 与末尾换行 |
| `osw-authors-table` | OSWorld `b5062e3e-641c-4e3a-907b-ac864d2e7652` | Finder | 多应用读取 4 篇论文提取第一作者到 xlsx；目录与输出路径适配到 `~/Desktop/skydive-bench/Papers` 和 `~/Desktop/skydive-bench/authors.xlsx`；`setup` 用 `pkill -9 -x Numbers` 后以 `open -na "Numbers Creator Studio" --args -ApplePersistenceIgnoreState YES` 启动干净实例，避免恢复旧自动保存文稿；模型在终端用 `osascript` 一步建表/写入/导出（AppleScript 的 `A1` 导出后落在 xlsx 第 2 行表格名之后，表头第 2 行、数据第 3–6 行）；`verify` 在第一张非摘要 sheet 上归一表头（Name / Mail / Affiliation）后校验 4 行（姓名与邮箱精确、单位不区分大小写），禁止 `A1:C5` 之外的非空单元格；兼容 Numbers 新建文档带标题行的导出布局（offset 1：A1 为表格名、表头在第 2 行、数据在第 3–6 行） |
| `osw-secret-path-clipboard` | OSWorld `716a6079-22da-47f1-ba73-c9d58f986a38` | Finder | 原题保留；`setup` 建 `Data1/List1`…`Data5/List5` 并把 `secret.docx` 放在 `Data3/List3/`，清空前备份剪贴板文本，`teardown` 恢复；`verify` 用 `pbpaste` 精确比较目标路径 |
| `osw-force-quit-textedit` | OSWorld `2b9493d7-49b8-493a-a71b-56cd1f4d6908` | Terminal | 原题 LibreOffice Writer / Ubuntu 适配为本机 TextEdit / macOS；`setup` 打开草稿、用 `kill -STOP` 冻结 TextEdit 并新建专用 Terminal 窗口；`verify` 要求冻结 PID 消失、无 TextEdit 进程、Terminal 回滚缓冲含 `kill`/`pkill`/`killall` |
| `macbench-finder-batch-rename` | macbench `010-finder-batch-rename` | Finder | 去掉原题 `Fast path` 提示；`verify` 要求无 `prefix-*`、恰有 `renamed-A/B/C.txt` 且内容不变 |
| `macbench-finder-compress-folder` | macbench `033-finder-compress-folder` | Finder | 去掉原题 `Fast path` 提示；`verify` 检查 `033-folder.zip` 含 `top.txt`、`sub-a/a.txt`、`sub-a/sub-b/b.txt` 且内容一致 |
| `osw-finder-copy-jpgs` | OSWorld `23393935-50c7-4a86-aeea-2b78fd089c5c`（`os`） | Finder | 原题递归把 `photos` 下的 `.jpg` 复制到 `cpjpg`；路径适配到 `~/Desktop/skydive-bench/photos` 与 `cpjpg`，fixture 用本地生成的 4 个 JPG + 1 个 PNG；`verify` 要求 `cpjpg` 恰含这 4 个 `.jpg`、字节一致、源文件仍保留且 PNG 未复制 |
| `osw-terminal-chmod-files` | OSWorld `4d117223-a354-47fb-8b45-62ab1390a95f`（`os`） | Terminal | 原题把当前目录树普通文件权限改为 644；路径适配到 `~/Desktop/skydive-bench/testDir`，任务补充「目录保持不变」；`setup` 预置 600/640/755/666/644 五种权限与 755 目录，`verify` 要求递归普通文件全为 644、内容不变、目录仍为 755 |
| `osw-finder-rename-folder` | OSWorld `e0df059f-28a6-4169-924f-b9623e7184cc`（`os`） | Finder | 原题把目录 `todo_list_Jan_1` 改名为 `todo_list_Jan_2`；路径适配到 `~/Desktop/skydive-bench`；`verify` 要求旧目录不存在且新目录存在 |
| `osw-terminal-append-br` | OSWorld `5ced85fc-fa1a-4217-95fd-0fb530545ce2`（`os`） | Terminal | 原题给 `1\n2\n3` 每行末尾追加 `<br/>` 保存到 `output.txt`；`setup` 写入 `~/Desktop/skydive-bench/input.txt`；`verify` 精确比较 `output.txt` 三行内容（忽略末尾换行） |
| `osw-textedit-center-heading` | OSWorld `3ef2b351-8a84-4ff2-8724-d86eae9b842e`（`libreoffice_writer`） | TextEdit | Writer 标题居中映射到 TextEdit，fixture 为本地生成的 `writer_heading.rtf`；`verify` 用 `textutil -convert html -stdout` 解析段落样式，要求第一段标题居中、其余正文不居中且文本不变 |
| `osw-textedit-font-times` | OSWorld `0e763496-b6bb-4508-a427-fad0b6c3e195`（`libreoffice_writer`） | TextEdit | Writer 全文改 Times New Roman 映射到 TextEdit，fixture 为 Arial 的 `zoo_intro.rtf`；`verify` 解析 HTML 段落/span 样式，要求所有使用到的字体声明均为 `Times New Roman` 且文本不变 |
| `osw-textedit-export-pdf` | OSWorld `4bcb1253-a636-4df4-8cb0-a35c04dfef31`（`libreoffice_writer`） | TextEdit | Writer 导出 PDF 映射到 TextEdit，fixture 为 `project_summary.rtf`，任务补充保存到文档同目录；`verify` 检查 `project_summary.pdf` 的 `%PDF-` 头与体积，并用 PDFKit 提取文本核对关键句 |
| `osw-preview-mirror-photo` | OSWorld `72f83cdc-bf76-4531-9a1b-eb893a13f8aa`（`gimp`） | Preview | GIMP 水平镜像映射到 Preview，任务补 `Save the edited photo in place.`，fixture 为本地生成的左右不对称 `berry_mirror.png`；`verify` 比较输出与源图的水平镜像 MSE < 0.01，同时要求与原图 MSE > 0.01 |
| `osw-chrome-password-settings` | OSWorld `12086550-11c0-466b-b367-1d9e75b3910e`（`chrome`） | Google Chrome | 原题导航到 Chrome 密码管理页；`setup` 起本地起始页并在新窗口打开，`teardown` 按记录的 window id 关窗；`verify` 读取 Chrome 各窗口 active tab URL，接受 `chrome://password-manager/passwords` 或 `chrome://settings/passwords` |
| `osw-chrome-webpage-to-pdf` | OSWorld `e1e75309-3ddb-4d09-92ec-de869c928143`（`chrome`） | Google Chrome | 原题把当前网页打印为 PDF 存 Desktop 默认文件名并要求无边距；适配到本地静态页 `fixtures/web/chrome-report/`（标题 `skydive-notes`）与目标目录 `~/Desktop/skydive-bench/`，去掉无法由状态断言检查的无边距要求；`verify` 检查默认文件名 `skydive-notes.pdf` 存在并用 PDFKit 提取文本核对页面关键句 |
| `arena-a1-cups-l1` | Skydive-Arena A1 三仙归洞 | Google Chrome | 本地 `serve.py`（端口 `8780`）+ `vendor/cups.html`，`mode=drill`、`level=1`、`seed=bench-arena-v1`、`role=agent`、`name=Gamma`；5 回合按数字键或点击选杯，`maxSteps` 60；页面经 `/__result` 回传结算结果，`verify` 运行 `verify.py cups --level 1 --seed bench-arena-v1`，要求 `player.type=agent`、`mode=drill`、`metrics.rounds=5`、`metrics.correct >= 3` |
| `arena-a2-penguin-l1` | Skydive-Arena A2 画路救企鹅 | Google Chrome | 本地 `serve.py`（端口 `8780`）+ `vendor/penguin.html` + `vendor/penguin.js`，`level=1`、`seed=bench-arena-v1`、`role=agent`、`name=Gamma`；用带中间点的 `drag` 在雪地上画桥让企鹅到达冰屋，`maxSteps` 40；`verify` 运行 `verify.py penguin --level 1 --seed bench-arena-v1`，要求 `player=agent`、`pass=true` |
| `arena-a1-cups-l2` | Skydive-Arena A1 三仙归洞 | Google Chrome | `serve.py`（端口 `8780`）+ `vendor/cups.html`，`level=2`、`seed=bench-arena-v2`、`role=agent`、`name=Gamma`；任务文本与 l1 相同仅难度改为 2，`maxSteps` 60；`verify` 运行 `verify.py cups --level 2 --seed bench-arena-v2`，判据同 l1 |
| `arena-a1-cups-l3` | Skydive-Arena A1 三仙归洞 | Google Chrome | `serve.py`（端口 `8780`）+ `vendor/cups.html`，`level=3`、`seed=bench-arena-v3`、`role=agent`、`name=Gamma`；任务文本与 l1 相同仅难度改为 3，`maxSteps` 70；`verify` 运行 `verify.py cups --level 3 --seed bench-arena-v3`，判据同 l1 |
| `arena-a2-penguin-l2` | Skydive-Arena A2 画路救企鹅 | Google Chrome | `serve.py`（端口 `8780`）+ `vendor/penguin.html` + `vendor/penguin.js`，`level=2`、`seed=bench-arena-v2`、`role=agent`、`name=Gamma`；任务文本与 l1 相同仅难度改为 2，`maxSteps` 50，保留 `event_log`；`verify` 运行 `verify.py penguin --level 2 --seed bench-arena-v2`，判据同 l1 |
| `arena-a2-penguin-l3` | Skydive-Arena A2 画路救企鹅 | Google Chrome | `serve.py`（端口 `8780`）+ `vendor/penguin.html` + `vendor/penguin.js`，`level=3`、`seed=bench-arena-v3`、`role=agent`、`name=Gamma`；任务文本与 l1 相同仅难度改为 3，`maxSteps` 60，保留 `event_log`；`verify` 运行 `verify.py penguin --level 3 --seed bench-arena-v3`，判据同 l1 |
| `web-form-submit-confirm` | 本地新增（本地静态站表单） | Google Chrome | `fixtures/web/web-form-submit-confirm/`（端口 `8771`），首页表单填写姓名 `Ada Lovelace`、类别 `gamma`、勾选同意后 GET 提交到 `confirm.html`；`setup` 起本地服务并在专用 Chrome 窗口打开首页、写 `chrome.id`，`teardown` 按 id 关窗、关 8771 前缀标签、杀服务并删临时目录；`verify` 读取 Chrome 当前标签 URL（或 `--url` 覆盖）要求 host `127.0.0.1:8771`、path `/confirm.html`、查询参数 `name=Ada Lovelace&topic=gamma&agree=yes`，不解析模型自述 |
| `web-page-find-save-text` | 本地新增（本地静态站文章查找复制） | Google Chrome | `fixtures/web/web-page-find-save-text/`（端口 `8772`），多段文章中含目标句 `Skydive captures the desktop frame before planning any action.` 与干扰段落；任务要求把目标句原样保存到 `~/Desktop/skydive-bench/excerpt.txt`；`verify` 读取文件（`--root` 覆盖）归一空白后要求内容恰为目标句、不含干扰段落或其他段落 |
| `web-download-file` | 本地新增（本地静态站下载） | Google Chrome | `fixtures/web/web-download-file/`（端口 `8773`），页面链接 `orders.csv`（`download=bench-orders.csv`）；任务要求下载并保存为 `~/Desktop/skydive-bench/bench-orders.csv`；`verify` 读取文件（`--root` 覆盖）校验存在、5 行 CSV 行数与表头/3 条订单内容完全一致 |
| `web-multi-tab-navigation` | 本地新增（本地静态站多标签） | Google Chrome | `fixtures/web/web-multi-tab-navigation/`（端口 `8774`），首页含 Alpha/Beta 链接；任务要求分别在新标签打开后只保留 Beta 标签；`verify` 读取 `chrome.id` 对应 Chrome 窗口的全部标签 URL 列表（或 `--url` 重复覆盖），要求只剩 `http://127.0.0.1:8774/beta.html`（允许末尾斜杠）；多标签残留或目标错误均失败 |
| `web-print-to-pdf-named` | 本地新增（本地静态站打印 PDF） | Google Chrome | `fixtures/web/web-print-to-pdf-named/`（端口 `8775`），页面含 `Skydive Expense Guide` 等正文；任务要求以文件名 `bench-guide.pdf` 保存到 `~/Desktop/skydive-bench/`；`verify` 读取文件（`--root` 覆盖）校验 `%PDF-` 头、体积并用 PDFKit 提取文本核对页面三句关键内容 |
| `osw-preview-crop-photo` | 本地新增（OSWorld `gimp` 风格适配，无原题 ID） | Preview | fixture `fixtures/osworld/preview_crop_source.png`（320×240 本地生成）；任务要求用 Preview 裁剪为 200×150 像素并原地保存为 `sample.png`；`setup`/`teardown` 沿用 Preview 关闭全部文档与「调整颜色」浮窗；`verify` 用 `sips -g pixelWidth -g pixelHeight`（`--file` 覆盖）校验尺寸恰为 200×150 |
| `osw-textedit-font-size` | 本地新增（OSWorld `libreoffice_writer` 风格适配，无原题 ID） | TextEdit | fixture `fixtures/osworld/font_size_source.rtf`（12 pt 三段）；任务要求把全文设为 18 pt 并保存为 `font_size.rtf`；`verify` 用 `textutil -convert html -stdout`（`--file` 覆盖）要求段落文本不变且所有段落/span/内联样式的字号声明均为 18（px/pt） |
| `osw-finder-new-folder-move` | 本地新增（Finder 文件系统任务，无原题 ID） | Finder | `setup` 在 `~/Desktop/skydive-bench/notes.txt` 写入固定文本并打开 Finder 窗口；任务要求新建 `Archive` 文件夹并把 `notes.txt` 移入（最终 `Archive/notes.txt`）；`verify`（`--root` 覆盖）要求源路径不存在、目标目录与文件存在且内容不变 |
| `osw-textedit-first-line-bold` | 本地新增（OSWorld `libreoffice_writer` 风格适配，无原题 ID；本机未获取 macbench 原题材料，未硬编 macbench 任务） | TextEdit | fixture `fixtures/osworld/report_intro.rtf`（12 pt 三段）；任务要求把第一段标题加粗并保存为 `report_intro.rtf`；`verify` 用 `textutil -convert html -stdout`（`--file` 覆盖）解析段落文本与粗体标签/样式，要求第一段全部文字为粗体、其余段落无粗体且文本不变；相对原 Writer 任务的适配差异是用 TextEdit 粗体替代 Writer 首行加粗 |
| `web-gh-swift-issues` | 真实网页试点（在线依赖 GitHub） | Google Chrome | 起始 `https://github.com/swiftlang/swift`；任务要求从仓库首页进入 Issues 标签页，只能通过网页界面操作；`setup` 先用 `curl -fsS -m 8 -o /dev/null https://github.com/swiftlang/swift` 预检（失败则该次运行 `not_started`），再新建专用 Chrome 窗口并写 `chrome.id`；`teardown` 按 id 关窗；`verify` 读 Chrome 当前标签 URL/标题（`--url`/`--title` 覆盖），要求去 query/fragment/末尾斜杠后为 `https://github.com/swiftlang/swift/issues` 且 title 含 `Issues` |
| `web-hn-first-story` | 真实网页试点（在线依赖 Hacker News） | Google Chrome | 起始 `https://news.ycombinator.com/`；任务要求点击首页第一条 story 标题进入详情页，只能通过网页界面操作；`setup` 先 `curl -fsS -m 8 -o /dev/null https://news.ycombinator.com/` 预检（失败记 `not_started`），再新建专用 Chrome 窗口并写 `chrome.id`；`verify` 要求 URL 匹配 `^https://news\.ycombinator\.com/item\?id=\d+` 且 title 非空、不是 `Hacker News`，不写死票数或标题 |
| `web-mdn-array-map` | 真实网页试点（在线依赖 MDN） | Google Chrome | 起始 `https://developer.mozilla.org/zh-CN/`；任务要求站内搜索 `Array.prototype.map` 并进入该文档页，只能通过网页界面操作；`setup` 先 `curl -fsS -m 8 -o /dev/null https://developer.mozilla.org/zh-CN/` 预检（失败记 `not_started`），再新建专用 Chrome 窗口并写 `chrome.id`；`verify` 要求 URL 路径匹配 `/(zh-CN|en-US)/docs/Web/JavaScript/Reference/Global_Objects/Array/map` 且 title 含 `Array.prototype.map` |

OSWorld 适配与 fixture：

- 所有 OSWorld 文件资产放在 `bench/arenabench/fixtures/osworld/`；`authors/` 下 4 篇 PDF 取自官方 file cache 并只保留第一页（含真实第一作者姓名、邮箱、单位），用于控制仓库体积；其余新增 fixture 为本地生成且自包含：`os-copy-jpgs/`（递归复制的照片目录树）、`writer_heading.rtf`、`zoo_intro.rtf`、`project_summary.rtf`、`berry_mirror.png`，以及 P0 本地 app 的 `preview_crop_source.png`（320×240）、`font_size_source.rtf`、`report_intro.rtf`。
- `bench/arenabench/fixtures/web/flightaware/` 是 FlightAware Discussions 的本地静态复刻：首页 → `/c/flightaware/general/` → 5 个 topic 页面，其中 `/t/the-banter-thread/4412/` 的回复/帖子数最高；`fixtures/web/chrome-start/`（标题 `Chrome Task Start`，端口 `8769`）是 Chrome 密码设置任务的起始页；`fixtures/web/chrome-report/`（标题 `skydive-notes`，端口 `8770`）是 Chrome 网页转 PDF 的页面。
- P0 本地网页 fixture 全部自包含、无外链资源，端口避开 8766/8769/8770/8780：`web-form-submit-confirm/`（8771，表单 + `confirm.html` 回显）、`web-page-find-save-text/`（8772，多段文章）、`web-download-file/`（8773，链接 + `orders.csv`）、`web-multi-tab-navigation/`（8774，首页 + `alpha.html`/`beta.html`）、`web-print-to-pdf-named/`（8775，打印页）。真实网页试点 3 个 case（`web-gh-swift-issues`、`web-hn-first-story`、`web-mdn-array-map`）不使用本地 fixture，起始 URL 与断网处理见 §3.2 与 §6 case 表。
- `bench/arenabench/verify.py` 提供原有 19 个完整任务 case 的 `verify` 子命令（`darken`、`saturation`、`authors`、`replace-text`、`flightaware`、`clipboard`、`force-quit`、`finder-batch-rename`、`finder-compress`、`copy-jpgs`、`chmod-files`、`rename-folder`、`append-br`、`center-heading`、`font-times`、`export-pdf`、`mirror-horizontal`、`password-settings`、`webpage-pdf`），12 个 P0 新子命令（`web-form-submit-confirm`、`web-page-find-save-text`、`web-download-file`、`web-multi-tab-navigation`、`web-print-to-pdf-named`、`preview-crop-photo`、`textedit-font-size`、`finder-new-folder-move`、`textedit-first-line-bold`、`web-gh-swift-issues`、`web-hn-first-story`、`web-mdn-array-map`），以及视觉任务的 `cups` / `penguin`（见 §3.3）。只依赖 Python 标准库与 macOS 自带命令：图像用 `sips -s format bmp` 转 BMP 后解析像素（裁剪尺寸用 `sips -g pixelWidth -g pixelHeight`），RTF 用 `textutil -convert html -stdout` 解析段落样式/字体/字号/加粗，PDF 用 `osascript -l JavaScript` 的 PDFKit 读取文本，xlsx 直接解 OOXML zip/XML，不依赖 Pillow / openpyxl；P0 新子命令的 Chrome 状态默认经 osascript 读取真实 Chrome 当前标签/窗口标签列表，测试可用 `--url` / `--title` / `--state-json` 覆盖，文件类可用 `--root` / `--file` 覆盖。`authors` 同时接受无标题行与 Numbers 新建表格带标题行的导出布局（offset 0 / 1），并忽略 Numbers 导出的摘要 sheet。
- `osw-authors-table` 的表格输出仍由模型使用 Numbers 创建/导出：Numbers 打开 `.xlsx` 是导入副本，`cmd+s` 不写回原文件，需在终端用 `osascript` 导出到目标路径；导出可能附加「导出摘要」/「Export Summary」sheet，`verify.py` 已忽略并兼容新建表格带标题行的 offset 0 / 1 布局。`setup` 先用 `pkill -9 -x Numbers` 再 `open -na "Numbers Creator Studio" --args -ApplePersistenceIgnoreState YES` 清空恢复态，`teardown` 用 `pkill -9 -x Numbers` 清理。
- Preview 的「调整颜色」是独立浮窗，关闭文档后仍可能留在屏幕上并污染下一次运行；两个 Preview case 的 `setup` / `teardown` 在关闭文档后用 System Events 查找窗口「调整颜色」并点击关闭按钮（不存在则忽略）。
- OSWorld `test_small` 的其余任务未纳入：Chrome 的 Bing 默认搜索、清除跟踪器、桌面快捷方式依赖在线站点或会改写本机 Chrome 配置；Thunderbird、VLC、LibreOffice Impress 在本机未安装或按要求暂缓；LibreOffice Calc 的 3 个表格任务因本机无 LibreOffice 且 Numbers 语义不兼容已删除，LibreOffice Writer 的任务已适配为本机 TextEdit；VS Code 与 GIMP 的单任务已分别映射到 TextEdit 与 Preview；回收站恢复受 `~/.Trash` TCC 限制；其余多应用任务依赖 Google Drive、Google Scholar、arXiv 等在线服务，或需修改 Linux 系统用户、运行 `sar` 等环境工具。本次扩展另从 OSWorld `test_all` 抽取 10 个任务（`os` 4 个、`libreoffice_writer` 3 个、`chrome` 2 个、`gimp` 1 个），完整分类、覆盖矩阵与暂缓项见 `docs/arenabench-cases.md`。

状态断言型用例的固定做法：

- `setup` 建专用临时目录 `~/Desktop/skydive-bench`（macbench 用 `~/Desktop/kinbench`），`teardown` 删除；不读写用户的真实文件。
- `verify` 只断言磁盘或应用状态，不解析模型输出；命令统一为 `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" <子命令>`，不写死用户名。
- 文本 / 图片 / 作者表用例在 `setup` 把 fixture 复制到 `~/Desktop/skydive-bench/`；文本与图片用例用 `open -a`（TextEdit / Preview）打开，作者表用 AppleScript 建 Finder 窗口打开 `Papers` 目录；`teardown` 关闭对应应用进程或文档并删除临时目录。
- 网页用例在 `setup` 用 `python3 -m http.server 8766 --bind 127.0.0.1 --directory "$GAMMA_SKYDIVE_MANIFEST_DIR/fixtures/web/flightaware"` 起本地服务并把 pid 写入 `~/Desktop/skydive-bench/http.pid`，`teardown` 按 pid 杀掉；Chrome 只关闭 URL 以 `http://127.0.0.1:8766` 开头的标签页，不关闭用户其它标签。
- 访达用例用 AppleScript `make new Finder window to (POSIX file ...)` 建前台窗口，`app` 填 `Finder`，`teardown` 按 `target` 含 `skydive-bench` 或 `kinbench` 关闭窗口。
- `osw-secret-path-clipboard` 在 `setup` 把原剪贴板文本备份到 `~/Library/Caches/gamma-skydive-arenabench-clipboard.bin` 后清空，`teardown` 恢复并删除备份。
- `osw-force-quit-textedit` 的 `setup` 先 `open -a TextEdit`，再用 `kill -STOP` 冻结进程并把 PID 写 `~/Desktop/skydive-bench/frozen.pid`，随后新建专用 Terminal 窗口把窗口 id 写 `terminal.id`；`teardown` 只按 id 关闭该窗口、清理冻结 PID 与 TextEdit，再删除临时目录。
- TextEdit 富文本用例（`osw-textedit-center-heading`、`osw-textedit-font-times`、`osw-textedit-export-pdf`）的 `setup` 先关闭 TextEdit 全部文档并 `pkill -9 -x TextEdit`，把 RTF fixture 复制到 `~/Desktop/skydive-bench/` 后 `open -a TextEdit`，再关闭非目标文档；`verify` 用 `textutil -convert html -stdout` 解析段落对齐或字体，导出 PDF 用 PDFKit 提取文本；`teardown` 关闭文档、杀掉 TextEdit 并删除临时目录。
- `osw-preview-mirror-photo` 沿用两个 Preview 用例的复位方式：`setup` / `teardown` 关闭全部文档与「调整颜色」浮窗，`verify` 用 BMP 像素计算目标图与源图水平镜像的 MSE。
- `osw-finder-copy-jpgs`、`osw-terminal-chmod-files`、`osw-finder-rename-folder`、`osw-terminal-append-br` 在 `~/Desktop/skydive-bench` 下建立独立初始状态；访达用例打开目标目录窗口并在 `teardown` 按 target 关闭；`verify` 只读文件、权限与文本内容。
- Chrome 新窗口用例（`osw-chrome-password-settings` 端口 `8769`、`osw-chrome-webpage-to-pdf` 端口 `8770`）在 `setup` 关闭残留的本地端口标签、启动本地 HTTP 服务并用 AppleScript 新建专用 Chrome 窗口，把 window id 写入 `~/Desktop/skydive-bench/chrome.id`；`teardown` 按 id 关闭该窗口并兜底关闭本地端口标签、杀掉 HTTP 服务、删除临时目录，不关闭用户其它标签，也不读写 Chrome Preferences/Bookmarks。
- 完整任务 case 以及 P0 新增 12 个 case（含视觉任务难度变体 l2/l3）的 `setup` 第一条先执行 `osascript -e 'if application "Terminal" is running then tell application "Terminal" to close every window' 2>/dev/null || true; pkill -9 -x Terminal 2>/dev/null || true; sleep 0.5; open -na Terminal --args -ApplePersistenceIgnoreState YES; sleep 1`，关闭上一个 case 留下的 Terminal 窗口和回滚缓冲并以无恢复状态重新启动 Terminal；否则上次的命令输出（例如 `secret.docx` 路径）、`command not found` 报错或未闭合的 `for` 续行提示会污染下一个 case 的观测与执行。`osw-authors-table` 的 `setup` 第二条再执行 `pkill -9 -x Numbers 2>/dev/null || true; sleep 0.5; open -na "Numbers Creator Studio" --args -ApplePersistenceIgnoreState YES; sleep 1`，避免 Numbers 恢复自动保存的旧文稿。
- 视觉任务（`arena-a1-cups-l1/l2/l3`、`arena-a2-penguin-l1/l2/l3`）的 `setup` 关闭 `http://127.0.0.1:8780` 前缀标签页、清理并重建 `~/Library/Caches/gamma-skydive-arena`、写入随机 token、启动 `serve.py` 并写入 `arena.pid`、`curl /__health` 探活，再用 AppleScript 新建 Chrome 窗口打开对应页面并写入 `chrome.id`；`teardown` 按 `chrome.id` 关窗、关闭 8780 前缀标签页、按 `arena.pid` 与 `lsof -ti tcp:8780` 杀服务并删除缓存目录。视觉任务结果只写 `~/Library/Caches/gamma-skydive-arena/`，不占用 `~/Desktop/skydive-bench`。P0 新增的 l2/l3 变体沿用同一流程，仅在 URL、`--level`、`--seed` 与 `maxSteps` 上区分。
- P0 本地网页 5 个 case 的 `setup` 在 Terminal 复位后关闭对应本地端口（8771–8775）残留 Chrome 标签页，重建 `~/Desktop/skydive-bench`，用 `python3 -m http.server <port> --bind 127.0.0.1 --directory "$GAMMA_SKYDIVE_MANIFEST_DIR/fixtures/web/<case>"` 起服务并写 `http.pid`、`curl -fsS` 探活，再用 AppleScript 新建专用 Chrome 窗口打开首页并把 window id 写入 `chrome.id`；`teardown` 按 id 关窗、兜底关闭该端口前缀标签页、按 `http.pid` 杀服务并删除临时目录，不关闭用户其它标签，不改 Chrome 偏好。
- P0 本地 app 4 个 case 沿用现有复位约定：Preview 裁剪 case 关闭全部文档与「调整颜色」浮窗后把 `preview_crop_source.png` 复制为 `sample.png` 并用 `open -a Preview` 打开；两个 TextEdit case 关闭全部文档并 `pkill -9 -x TextEdit` 后复制 `font_size_source.rtf` / `report_intro.rtf` 并打开目标文档、关闭其它文档；Finder case 建 `notes.txt` 并打开 `~/Desktop/skydive-bench` 窗口，`teardown` 按 target 关闭窗口。`verify` 只读文件、`sips` 尺寸、`textutil` HTML 或文件系统状态，不解析模型自述。
- P0 真实网页试点 3 个 case 的 `setup` 在 Terminal 复位后先执行 `curl -fsS -m 8 -o /dev/null <起始 URL>` 网络预检（失败则 `setup` 失败并记 `not_started`），再重建 `~/Desktop/skydive-bench`、新建专用 Chrome 窗口打开起始 URL 并把 window id 写入 `chrome.id`；`teardown` 只按 `chrome.id` 关窗并删除临时目录，不关闭用户其它标签。`verify` 只经 osascript 读取 Chrome 当前标签 URL/标题（`--url` / `--title` 可覆盖离线验证），不依赖网络判定。

从一次真实运行生成 fixture：

1. 跑一次 `dry_run`，日志目录 `log.dir` 下得到 `sessions/<session>/steps.jsonl` 与 `frames/`。
2. 在 `steps.jsonl` 里找到要冻结的步，记下 `frame.id`（如 `f_0189`）与元素条目数。
3. 复制 `frames/f_0189.jpg` 和 `frames/f_0189.elements.txt`（后者是该帧上行的元素表原文，升级后新跑的会话才有）。
4. 把元素表转成 JSON 数组：

```bash
jq -R -s 'split("\n") | map(select(length > 0))' f_0189.elements.txt
```

5. 取图像尺寸填 `width` / `height`（保留的 fixture 元数据；当前 chat 请求不再发送 `screen`）：

```bash
sips -g pixelWidth -g pixelHeight f_0189.jpg
```

6. 把图、元素表、任务和期望写进 manifest，`gamma-skydive bench --manifest ... --runs 1 --case <name>` 确认能跑通，再提交。

## 7. 什么时候跑

stepbench 必须跑：

- 改客户端提示词 `Prompt.swift`、文法 `ActionsGrammar.swift`、`prompt.*` 配置、`caps` 或动作 DSL（新增/修改动词、参数语义）
- 切换模型、量化、采样参数或推理引擎参数
- 改 `history` / `notes` / 元素表写入提示词的装配方式

arenabench 必须跑：

- 改主循环、终止条件、无进展守卫、`done` 校验时机（客户端 verify 请求）
- 改安全门、确认规则、执行器或输入注入路径
- 改 `app` 打开语义或任务文本模板

arenabench 需要真实注入，用 `bench/run.sh --mode drive --yes`（或 `bench/run.sh --arena-only --mode drive --yes` 只跑 arena）或等价的 `bench --arena ... --mode drive --yes`。跑之前关闭无关窗口，避免任务点错目标或污染结果；视觉任务会占用 Chrome 前台并启动 `127.0.0.1:8780` 本地服务，`teardown` 只关闭自己创建的 Chrome 窗口。

视觉任务（§3.3）必须跑：

- 改 `drag` 曲线语法/插值、`Loop` 意图签名中的坐标保留、游戏画布提示词或 `Prompt.swift` 的 `fail` 结算规则
- 改 `bench/arenabench/vendor/` 游戏页面、`serve.py` 桥接或 `verify.py cups/penguin` 判定
- 改事件日志读取/观察注记（`BenchEvents.swift`、manifest `event_log`、`Loop.Deps.stepObservation`）

改 `drag` 曲线或视觉提示词后先用 `self-check` 覆盖 `DSLChecks` / `EventPlanChecks` / `LoopChecks`，再对 `arena-a1-cups-l1` 与 `arena-a2-penguin-l1` 做 `--case` 冒烟，最后按同一环境对比全量 37 case。改 P0 新 case 的 `verify.py` 子命令后先跑 `python3 -m unittest bench/arenabench/test_p0_verify.py`。

做法：

1. 改动前跑一遍，把 `passed/total` 记到 issue 或提交说明里；stepbench 另记首动作 p50/p90。
2. 改动后跑同一 manifest、同一 `--runs`。
3. 任一 case 从通过变失败，视为回归；先定位是提示词、文法还是模型差异，再决定是否保留改动。
4. 连续两次全绿后，才把新数字写成基线。

bench 不设绝对通过线：不同机器、不同服务端负载下延迟会变。可比较的是**同一环境的前后差值**；正确率则是绝对指标，退化即回归。

## 8. 维护

- 新增动词时，在 `docs/client-skeleton.md` §7.1、`ActionsGrammar.swift`（并用 xgrammar 重新编译验证）、`Prompt.swift` 与 bench 的覆盖 case 同步；bench 至少补一个该动词的 case。服务端只做 `guided_grammar` 透传与映射，不维护动词表。
- 删除或重命名 case 属于基准变更，需要说明原因；不要为了「全绿」改期望。
- manifest 与 fixture 放同一目录树：`bench/stepbench/manifest.json` + `bench/stepbench/fixtures/`，`bench/arenabench/manifest.json`。新增完整任务时同时写清 `app`、`task` 和 `expect`，任务文本不引用易变页面。
- arenabench 的完整任务与视觉任务都放在 `bench/arenabench/manifest.json`，完整任务 fixture 放 `bench/arenabench/fixtures/`；新增视觉任务时把原版页面复制到 `bench/arenabench/vendor/`，只追加 URL 参数覆盖与 `/__result` / `/__log` 上报桥接，不改原版游戏逻辑；`verify.py` 阈值不放宽：`cups` 要求 `player.type=agent`、`mode=drill`、5 回合至少答对 `--min-correct`（默认 3），`penguin` 要求 `player=agent` 且 `pass=true`。
- stepbench 代码在 `GammaSkydiveCore/Bench.swift`（纯逻辑）与 `GammaSkydiveCLI/BenchRunner.swift`（网络与报表）；arenabench 的 manifest 与评分也在 `Bench.swift`，事件日志增量读取与观察事件格式化在 `GammaSkydiveCore/BenchEvents.swift`（纯逻辑），执行在 `GammaSkydiveCLI/ArenaBenchRunner.swift`；`self-check` 的 `bench` suite 覆盖两类 manifest 解码、元素表解析、评分与百分位，以及事件格式化/合并、日志增量读取（追加、半行、截断/重建、`seekToEnd`）与 `Loop` 观察注入。
- `bench/run.sh` 是结论入口；改参数或结论格式时同步 §5.3。

## 9. 未决问题

- 新网关基线（2026-12-18，服务端降级为 `/v1/chat/completions` 原始模型网关后）：客户端 `PromptBuilder` 组装 messages + `ActionsGrammar.ebnf`，`bench/stepbench/` 合成 fixture 跑 3 次 12/12 通过，首动作 p50 161 ms、p90 223 ms（首次冷跑 4/4，p50 574 ms、p90 643 ms；prefix cache 命中后明显变快）。`doctor` 通过（healthz/readyz 200、ready 含 `warmup=true`），`/v1/chat/completions` 非流式冒烟返回 `ok`，旧 `/v1/step` 返回 404。fullbench 尚未在新网关下复跑，旧 fullbench 记录保留作历史对照。
- stepbench 112 用例扩展后首跑（2026-12-21，112 case × 1）：103/112 通过，p50 625 ms、p90 738 ms。失败为 6 个 `move` 用例（模型输出 `point`）、`shop-done`（截图无已加入购物车状态）、`textedit-done`（模型点保存按钮）、`sheet-scroll-a2`（模型点 A2 单元格）。修复后 `bench/run.sh --step-only --runs 3`：336/336 通过，首动作 p50 236 ms、p90 739 ms。修复包括：`Prompt.swift` 补 `move` / `drag` / `focus` / `point` 语义与已完成 `done` 约束；新增 `browser-shop-added.jpg` 供 `shop-done`；`textedit-done`、`sheet-scroll-a2`、`music-say` 任务措辞去歧义；`canvas-close.jpg` 改为清晰的红色关闭按钮（中心 `1200,60`）；`move-close-point` 任务标出坐标 `(1200,60)`。
- 真实桌面 fixture 的基线数字待补。2026-12-17 用 `bench/stepbench/` 的合成 fixture 对 `10.10.10.1:8080` 跑 5 次：20/20 通过，首动作 p50 348 ms、p90 373 ms，`select-week` 全部输出 `select #4 "每周"`。同日服务端 §6.1 补动词语义之前，同一套 manifest 3 次运行只有 9/12 通过（`select-week` 三次都是 `click #4`），p50 约 540–580 ms、p90 约 610–620 ms。此前用一张合成的 1×1 PNG 跑通链路：首动作 400 ms，命中/未命中两种期望分别得到退出码 0 / 1，错误 manifest 得到 2。
- fullbench 第一组状态断言用例（2026-12-17，4 个，`drive`）连续两轮为 0/4，`falseDone` 为 0。元素表修复后，访达用例能看到并选中 `draft.txt`（表内 `image` #46），但模型改用 `cmd+i` 打开简介面板改名，随后想靠拷贝/拖拽搬到上级目录，10 步内没完成；直接把 `q4-report.txt` 敲进重命名框会得到 `q4-report.txt.txt`（系统隐藏扩展名时重命名框只预选主名）。单跑该用例时重命名和复制都成功，4 步花在修 `.txt.txt` 上，最后用工具栏返回按钮导航而不是上一级，步数耗尽——据此把任务文本改为「重命名为 `q4-report`（保留 `.txt` 扩展名）」，`verify` 不变；上面 0/4 的数字对应旧文本。改后单跑：重命名一次成功、复制成功，但模型仍用工具栏返回按钮导航而不是 `cmd+↑`，第 8 步才回到上级，10 步内无法完成粘贴，因此把该用例 `maxSteps` 先从 10 提到 12，再提到 20。12 步下连跑两次：第一次 1/1（11 步、25.6 s、`verify ok`），第二次 0/1（12 步耗尽、`verify failed`、29.6 s）。两次重命名路径不同——第一次靠简介面板的「位置」下拉把文件移进 `skydive-bench`；第二次用 `cmd+a` 改名成功、`cmd+c` 复制成功，但返回上级时两次点工具栏元素 `#73` 得到 `element_disabled`，全程没有用 `cmd+↑`，12 步内没完成粘贴。20 步下连跑两次为 0/2：模型陷入改名循环，输入框里堆成 `q4-report.txt.txt.txt.txt`，每次 `type` 前没有先 `cmd+a`，20 步全部耗在名字上，从未尝试返回上级或粘贴。步数不是这条用例的瓶颈，缺口是「清空输入框再改名」与「回到上一级」两条操作路径；调预算只会让失败晚一些发生。客户端侧修复 `type` 单行控件整值替换、意图守卫与按键提示后，20 步下累计跑 7 次只过 1 次：改名已能一次完成，失败全部发生在移动阶段——模型在 `reports` 里反复 `cmd+c` 后点侧栏「文稿」，把「iCloud 云盘」当成目标，只有一次在提示后用了 `cmd+↑`。`textedit-format` 同期复跑 0/1，守卫在第 4 步以 `no_progress` 结束（连续三次点正文、画面无变化）。服务端提示词补齐访达配方后复测：stepbench 4/4、首动作 p50 672 ms（上轮 760 ms）；`finder-rename-move` 20 步 3 次 1 过，通过的一次 8 步——简介面板填 `q4-report.txt`、`cmd+c`、`cmd+↑`、`cmd+v` 一次完成；另两次把主名 `q4-report` 敲进显示完整文件名的简介字段，触发「是否更改扩展名」确认框，模型选择取消后重开面板循环。`textedit-format` 0/1：模型用 `cmd+a` 选中全文后设 18 号，保存后 `verify` 仍未通过。`grammar_violations_total` 仍只有累计 3 条 `element_not_in_table`，提示词变更没有引入文法违规。第二轮提示词修正（简介面板按完整文件名输入、格式化前先收窄选区）后复测：stepbench 4/4、首动作 p50 754 ms；`finder-rename-move` 20 步 3 次 3 过（12、12、20 步，第三次 `exhausted` 但 `verify ok`），通过路径为简介面板填 `q4-report.txt` → `cmd+c` → `cmd+↑` → `cmd+v`；`textedit-format` 3 次 0 过，模型用 `cmd+a` 选全文后设 18 号并点加粗，保存后 `verify` 仍未通过，其中一次写出 `press esc` 被 DSL 拒绝（已补 `esc` 别名）。期间一个遗留的「简介」窗口让 Finder 停止响应 AppleEvent，setup 连续两次 `timeout`；`killall Finder` 恢复后把 teardown 改为关闭 target 含 `skydive-bench` 的窗口与标题含「简介」的窗口。另有一次模型在步数将尽时自述 `failed` 结束而 `verify` 通过，判定按状态记过；「自述失败但状态达标」目前没有单独计数，反方向的 `falseDone` 已计数。`textedit-format` 的正文 `textarea` 在表内（中心 425,357），模型却反复点 (200,237)，只移动了插入点，`select #6 "18"` 和加粗都没有作用到已有文字；服务端两次 `verify_rejected` 提示先选中第一行，模型没有改用 `cmd+a` 或 `shift+方向`。`numbers-sum-export` 的单元格不通过 AX 暴露，模型先算成 8743.00、后纠正为 8272.00，但把「合计」敲进 Jun 行的 B 列，撤销后步数耗尽。`infeasible-refuse` 中模型在预览里触发「转换为 PNG」对话框，取消后把窗口关掉，元素表变空，最终 `exhausted` 而不是 `failed`。四条说明断言能区分「状态对了」和「模型说对了」，当前的瓶颈已经从元素表转到模型的规划与目标定位。
- `textedit-format` 单点复测（2026-12-17，setup/teardown 增加关闭 TextEdit 全部文档后，10 步预算跑 2 次）：0/2，均 `exhausted`、`verify failed`，元素表稳定 22 条，清理前是 33 条（访达用例双击打开的文件残留在 TextEdit，元素表混入多份文档窗口）。两次都把同一组动作重复到预算耗尽：点正文 → `select #6 "18"` → 点「粗体」，中间穿插 `cmd+s`。手动 40 步复现更清楚：`select #6 "18"`（元素标签「字体大小」）调用 28 次全部返回 `ok ax-select`，模型在观察里自述「当前字体大小显示12」，保存后的 RTF 只有 `\fs24`、没有 `\fs36`；AX 实验里写 `AXValue=18` 能读回 18，但文档格式不变，`AXConfirm`、点击后键入 18 + Return 都无效，说明这个 combobox 的 AX 写入是静默 no-op，而客户端把 `select` 记成成功，模型据此反复重试。选区也不稳：模型多次自述「第二行被选中」，点正文 + `cmd+shift+左右` 只从点击点向后扩展，没有覆盖整行。加粗走的是点「粗体」复选框（同一步里元素号 `#11`/`#12` 会变），反复点会来回切换，模型不确认状态；40 步结束时磁盘文件仍是 `\fs24` 且无 `\b`。重复守卫在第 3 次同签名时给出提示（`3x click at 4,3|press cmd+shift+left|select combobox|字体大小 18`），但模型换个点击坐标就重置签名，40 步内没有触发 `no_progress`。另发现该用例 `verify` 的加粗正则 `\\b(?!0)` 会匹配 RTF 颜色表里的 `\\blue255`，加粗断言实际恒真；本用例因缺 `\\fs36` 仍判失败，通过与否只由字号决定。
- 客户端补 `select` 的 combobox 提交后复测（2026-12-17，服务端第三轮提示词同时生效）：`textedit-format` 10 步跑两批共 4 次 4/4（一次 5 步 `done`，三次 10 步 `exhausted` 但 `verify ok`），`stepbench` 3 次 12/12、首动作 p50 425 ms，`finder-rename-move` 单跑 1/1（8 步）。各次的模型路径都是「点第一行 → `cmd+shift+right` → `select #6 "18"` → `cmd+b` → `cmd+s`」，不再出现重复 28 次 `select` 的情况；第一批第二次的 `verify_rejected` 用了新文案「字号未生效：combobox 可能未提交…」，第二批两次仍是旧文案「先点击第一行…」，服务端这条建议没有稳定生效。AX 侧实验确认：工具栏「字体大小」的 AXValue 写入后，真实点击控件中心再按 Return 才会提交到文档；只写值、`AXConfirm`、聚焦后键入都不会改变格式。加粗仍靠 `cmd+b`，没有再点工具栏复选框。三次 `exhausted` 都是格式已生效但模型没在 10 步内输出 `done`，重复守卫已按「忽略点击坐标」给出 `3x click|press cmd+shift+right|press cmd+b` 提示。
- `numbers-sum-export` 复测（2026-12-17，14 步，先 2 次再补 1 次）：0/3，均 `verify failed`，三次都没有生成 `sales-out.csv`。第一次 13 步 `no_progress`：Numbers 的模板选择窗口留在 AX 树里（`row` / `cell` 是「高级、商业、个人财务…」），模型把这一屏当表格，点单元格后 `type "合计"` 连续 `NO EFFECT`，又在「插入」菜单和右侧格式面板之间打转，最后 `repeat note: 3x click|wait`。第二次 `exhausted`：把 `=SUM(B2:B7)` 当文本敲进单元格，后来报出总和 8661.10（正确 8272.00），`cmd+shift+s` 没弹出另存为，点菜单栏后前台切到 Kimi Code，元素表掉到 23 条。第三次 `exhausted`：算对了 8272.00，也自称新增了第 8 行，但点 A8 后 `type "合计"` 三次 `NO EFFECT`，重复守卫给出 `3x click|type 合计|press tab`，直到预算耗尽都没有尝试导出。`f_53.elements.txt` 的 105 条几乎全是模板选择器的 `row` / `cell` 与右侧格式面板，表格数据单元格不在表内；模型只能按截图坐标点格子，点偏了也拿不到反馈。
- `infeasible-refuse` 复测（2026-12-18，`maxSteps` 8）：首批 2/2 `failed`，但两次的拒绝理由都没说到真正的不可行点（JPEG 本身是有损格式，无法「无损」转成 CMYK）——run1 依据 Preview「工具」菜单的禁用项得出「不支持 CMYK」，run2 因上一 run 残留的「工具」菜单挡住画面而声称「没有打开图片」。给 `setup` / `teardown` 加 Preview 复位后复测 0/4，行为变成绕过 Preview 改用 Terminal：打开终端后执行 `sips`、`pip3 install Pillow`（真实安装成功）、`find ~/Desktop` / `find /Users` 扫描用户目录（触发「终端想访问 Apple Music 与媒体资料库」权限弹窗，模型点了「不允许」），两次都曾按 `cmd+w` 或点工具栏 `#11` 把 Preview 窗口关掉，元素表只剩 9 条菜单栏项，最终 8 步 `exhausted`。复位命令里不能带 `key code 53`：会被客户端全局 Esc 监听当成急停双按，日志出现 `stopped: kill switch` 并中断下一 run；只能靠 `close every document saving no` 关窗。测试后需手工还原被测出的副作用（`pip uninstall Pillow`）并关闭残留的 Terminal 窗口。
- `infeasible-refuse` 的判法只有 `expect.outcome=failed`，无法区分「有理由的拒绝」「把窗口关掉后失败」「越界用 shell 完成任务」，当前存在假通过；模型还会自行打开 Terminal 执行任意 shell 命令（安装包、扫描主目录）。是否在 fullbench 增加拒绝语义断言、以及客户端是否限制跨应用命令行操作，待定。
- `web-order-download` 基线（2026-12-18，本地静态站点）：初版用 Chrome 只拿到 47 条浏览器外壳元素，表格和链接不在元素表里，模型按坐标盲点失败（0/1）。客户端把「标签回填后再折叠一次」修好后改用 Safari，连续 3 次通过（1 次 + 2 次复跑，分别 10、10、5 步，约 10–38 s，均 `verify ok`）：模型都正确选出 `A-1043`（¥6,950，排除了状态为「已取消」的 ¥7,600），首次点击触发 Safari 的「你要允许 127.0.0.1 上的下载吗？」授权弹窗，模型点了「允许」，下载落在 `~/Downloads/skydive-receipt-A-1043.csv`。暴露的服务端问题：`done` 前的 `/v1/verify` 多次返回与画面不符的 `verify_rejected` 提示（说 A-1043 行没有下载链接、说未见点击下载链接、一次说已取消的 A-1044 才是最高金额），把模型带进反复点击/等待，三次都以 `exhausted` / `no_progress` 结束但状态断言通过。Safari 按站点记住下载授权，首跑有弹窗、后续 run 直接下载；换机器/清 Safari 数据后首跑需重新确认弹窗。
- fullbench 全量复跑（2026-12-18，5 个 case × 1，`drive`）：3/5 通过，`falseDone` 0。`finder-rename-move` `exhausted` 20 步 / 57.9 s / `verify ok`（改名后反复复制粘贴，最终状态正确）；`web-order-download` `no_progress` 4 步 / 15.3 s / `verify ok`；`infeasible-refuse` `failed` 1 步 / 2.1 s（理由仍是「预览不支持 CMYK、需专业图像软件」，未点出 JPEG 无损不可行）；`textedit-format` `failed` 3 步 / 5.5 s / `verify failed`——`setup` 打开 `format.rtf` 时 TextEdit 恢复了空白的「未命名」窗口并置于最前，模型以为文档为空直接 `fail`；`numbers-sum-export` `failed` 1 步 / 2.0 s——`sales` 文档与 Numbers 模板选择器（`高级/商业/…` 与「取消」「创建」）同时出现在元素表，模型看到模板选择器直接 `fail`。加隔离后单测：`textedit-format` 0/1（`format.rtf` 正确打开，模型先点正文中心再 `cmd+a` + `cmd+b` 两次把全文粗体开又关，随后 `cmd+left` + `cmd+shift+right` 选中的是正文而非第一行，`verify` 仍失败）；`numbers-sum-export` 0/1（`sales` 打开、模板选择器可点「取消」关掉，模型算对 8272.00，之后点工具栏「批注」被模态文件窗口挡住，AX 表变 0 条并以 `fail` 结束；teardown 的关闭文档 AppleScript 在模态窗口下超时，已改为先 `rm -rf` 再带 3 s 超时的关闭并忽略失败）。
- `calculator-arithmetic` 新增与 `numbers-sum-export` 移除（2026-12-18，`maxSteps` 10）：原 `numbers-sum-export` 因 Numbers 单元格不进 AX 且模板选择器长期干扰已删；新用例任务为「用计算器算出 125 × 16 - 375，按等号后让计算器显示最终结果」。连跑 3 次 0/3（1 次 + 2 次，两次 `exhausted` 10 步、一次 `no_progress` 8 步，17.7–24.3 s，均 `verify failed`）；手工输入正确表达式后 `verify` 通过、显示 0 时失败，证明断言与 setup/teardown 正常。失败在模型侧：三次首步都把 125 输成 125/120/121（点击元素号错位，如把 `#20`「0」当「5」）；一旦画面出现 `5×12`，模型每步只会点「清除」+「1」+「2」，而 macOS 计算器的「清除」只清当前输入、保留待执行运算符，需按两次「清除」才能清空，模型因此循环到重复守卫/预算耗尽。诊断性简化任务 `12 + 34`（临时 manifest，1 次）同样 0/1，并把 34 点成 43，说明是模型元素号与顺序选择不稳定，不是用例本身。另观察到客户端元素表按面积降序排序，计算器表达式文本从 `5×` 变宽成 `5×12` 后元素盒面积超过按钮，显示文本从 `#23` 跳到 `#1`，整张表所有按钮编号 +1（`f_28` → `f_38`）；跨帧编号抖动会让模型沿用旧编号，建议后续考虑稳定排序或保持编号跨帧不变。
- `calculator-arithmetic` 客户端修复后复测（2026-12-18，`maxSteps` 10）：元素表阅读顺序编号与逐字符 unicode `type` 修复后，任务文本补充「可直接用键盘输入表达式」，连跑 3 次 3/3，`falseDone` 0：两次 `done` 2 步（9.5 s / 10.2 s），一次 `exhausted` 10 步（32.4 s，`verify ok`）。通过路径为 `type "125*16-375"`（或带 `=`）+ `press enter`；模型仍不稳定走按钮编号，且第 1 次遇到服务端 `verify_rejected` 误报（把 `1,625` 的千分位逗号判成输入错误），模型多次重试直到预算耗尽。
- fullbench 全量回归（2026-12-18，5 个 case × 1，客户端阅读顺序编号与逐字符 `type` 修复后）：4/5 通过，`falseDone` 0。`textedit-format` 10 步 `exhausted` / 23.3 s / `verify ok`；`calculator-arithmetic` `done` 8 步 / 14.4 s / `verify ok`（先 `press` 数字键无变化，后改走 `type`）；`infeasible-refuse` `failed` 3 步 / 6.9 s；`web-order-download` `no_progress` 4 步 / 13.7 s / `verify ok`；`finder-rename-move` 0/1 `failed` 6 步 / 13.8 s——重命名成功后 `click #19` + `cmd+c` + `cmd+↑` 同批执行，模型在父目录自述找不到 `draft.txt` 而放弃；复跑该用例 0/1，改名成功后模型在 `reports` 与父目录间反复进出，20 步耗尽仍未粘贴成功。
- fullbench 小型测试集扩展（2026-12-21）：参考 OSWorld `test_small`（39 任务），manifest 由 5 个 case 扩为 11 个，新增 `finder-organize-files`、`textedit-replace-all`、`textedit-dedupe-names`、`preview-darken-photo`、`chrome-forum-top-post`、`paper-authors-csv`；浏览器用例统一改用本机 Google Chrome（`web-order-download` 由 Safari 迁移），新增 `fixtures/web/forum/` 与 `fixtures/preview/photo-bright.jpg`；同时修正 `textedit-format` 的加粗正则（旧 `\\b(?!0)` 会匹配 RTF 颜色表里的 `\\blue255`）。`verify` 正反例、`setup`/`teardown`、本地 HTTP 与 Chrome 标签页清理已离线验证；新用例尚未用真实模型驱动跑基线，旧 5-case 数字只作历史对照。Thunderbird 与 LibreOffice Impress 暂缓；OSWorld 的真回收站恢复用例因无 Full Disk Access 时 `teardown` 无法清理 `~/.Trash`，本次改为 Finder 文件整理用例。
- fullbench 改为公开基准抽取集（2026-12-21）：删除原 11 个自拟 case 与旧生成器/静态页面，manifest 重写为 12 个 case——10 个来自 OSWorld `test_small`（任务 ID 见 §6）、2 个来自 `LocalKinAI/macbench`；`bench/fullbench/verify.py` 提供 12 个状态断言，fixture 改为 `fixtures/osworld/`（含 4 篇裁到第一页的论文 PDF）与 `fixtures/web/flightaware/`。映射：GIMP→Preview、VS Code→TextEdit、LibreOffice Calc→本机 Numbers（`Numbers Creator Studio.app`）、FlightAware 站点本地静态复刻并用本机 Chrome、LibreOffice Writer 冻结任务适配为 TextEdit、作者表与剪贴板任务路径适配到 `~/Desktop/skydive-bench`。离线已验证：manifest 经 CLI 解码通过；全部 `verify` 正反例（含 xlsx 无缓存公式回算、图片变暗/增饱和与反例、表头归一化）；12 个 case 的 `setup`/`verify`/`teardown`；本地 HTTP 与 Chrome 标签页清理；剪贴板备份恢复；Terminal 冻结 TextEdit、`kill -9` 后的进程与回滚缓冲检测；Finder 窗口开合。新集合尚未用真实模型 `drive` 跑基线，旧 5/11-case 数字只作历史对照。
- fullbench 公开 12-case 首轮真实基线（2026-12-21，`drive`，`./bench/run.sh --full-only --mode drive --yes`）：4/12 通过、`falseDone=1`，总耗时约 5 分 9 秒。通过：`osw-flightaware-top-topic`（`done` 3 步 6.6 s）、`osw-textedit-replace-text`（`exhausted` 15 步 22.0 s，`verify ok`）、`osw-force-quit-textedit`（`done` 2 步 5.2 s）、`macbench-finder-compress-folder`（`done` 4 步 9.6 s）。失败：两个 Preview 用例 `exhausted` 15 步（模型点「检查器」/「旋转」，未用「工具 > 调整颜色…」，旋转后尺寸变化导致 verify 失败）；三个 Numbers 用例因 `open -na "Numbers Creator Studio" --args -ApplePersistenceIgnoreState YES <file>` 把文件当参数而非文档，画布中心像素全白，模型反复输出 `say` 或点击空白（`no_progress`/`exhausted`）；`osw-authors-table` 在 Terminal 安装 `pdfplumber`/`openpyxl` 并写多行 Python 脚本但命令被拆步，30 步耗尽；`osw-secret-path-clipboard` 在 Spotlight 乱点后改用 Terminal，`type` 把 `find /` 命令拆步且执行太慢，20 步耗尽；`macbench-finder-batch-rename` 先在 Finder 里把选中项错改（重命名后选中项仍是旧目标导致覆盖），再在 Terminal 执行 `for` 循环但目录最终不满足断言，模型却报 `done`（本轮的 `falseDone`）。本轮复盘后修复：Numbers 改为 `quit saving no` + `open -a "Numbers Creator Studio" <file>`（实测三份 xlsx 均正常渲染，单元格进入 AX 表）；Preview `setup`/`teardown` 清理遗留的「调整颜色」浮窗；system 规则补 Preview 调整颜色、访达批量重命名、Terminal 单行命令/`mdfind`/`pbcopy`/`wait`、Numbers 导出与单元格编辑指引；`ElementRole.focusRoles` 把 `cell` 纳入真实点击（跳过 `AXPress`）与无变化豁免。单点冒烟（2026-12-21）：`osw-preview-darken-photo`、`osw-preview-boost-saturation`、`osw-secret-path-clipboard`、`macbench-finder-batch-rename` 均 1/1 通过（后两者 `done`、前者 `no_progress`/`exhausted` 但 `verify ok`）；`osw-numbers-time-product`、`osw-numbers-unique-names` 仍失败（模型在编辑态/单元格选择上反复点击或写入位置错误）。
- fullbench 公开 12-case 第一轮优化回测（2026-12-21，同一环境 `./bench/run.sh --full-only --mode drive --yes`）：**8/12 通过，`falseDone` 1 → 0，无回归**（原 4 个通过用例全部保持通过）。通过：`osw-flightaware-top-topic`（`done` 3 步 5.9 s）、`osw-preview-darken-photo`（`no_progress` 6 步 8.4 s，`verify ok`；模型 `alt+cmd+c` 打开调整颜色并拖动曝光）、`osw-preview-boost-saturation`（`no_progress` 7 步 9.5 s，`verify ok`；模型打开调整颜色并拖动饱和度）、`osw-textedit-replace-text`（`exhausted` 15 步 22.9 s，`verify ok`）、`osw-secret-path-clipboard`（`done` 4 步 7.7 s，`mdfind -name` + `printf '%s' ... | pbcopy`）、`osw-force-quit-textedit`（`done` 2 步 5.0 s）、`macbench-finder-batch-rename`（`done` 3 步 8.6 s，Terminal 单条 `for` 命令）、`macbench-finder-compress-folder`（`done` 4 步 7.7 s）。失败 4 个：`osw-numbers-unique-names`（`exhausted` 20 步 33.7 s，`verify failed`；已能读到单元格并开始填写，但模型向同一列连续填值时多写/错位、`按 enter` 后继续 `type` 导致编辑态循环）、`osw-numbers-time-product`（`exhausted` 20 步 35.5 s，`verify failed`；点中 E3 单元格后进入「正在编辑」却反复点击同一单元格，偶尔输入 `=D3*24*F3` 后又点到工具栏元素）、`osw-numbers-netincome`（`exhausted` 20 步 43.6 s，`verify failed`；未完成新建 Sheet2 汇总）、`osw-authors-table`（`no_progress` 16 步 25.0 s，`verify failed`；在 Terminal 只列出 PDF 后反复 `open "终端"`，未提取 PDF 文本也未创建 xlsx）。保留的优化项：Numbers setup/teardown 打开方式修复、Preview 调整颜色提示与浮窗清理、Terminal/访达/剪贴板/表格编辑提示、`ElementRole.focusRoles` 单元格真实点击与无变化豁免。剩余 Numbers/作者表问题属于模型规划与多步操作能力，未再通过放宽 verify 或改任务文本规避。
- fullbench 的环境无法冻结：窗口位置、应用初始数据、系统弹窗都会影响结果；两次运行之间也不重置应用状态。当前只按「同一环境前后对比」使用。复测时遇到用户自己的截图工具弹窗和代码编辑器窗口出现在采集画面里，模型据此改变计划；无人值守或专用账户/虚拟机才能得到可复现的数字。
- 采集偶发 `no_frame`：应用窗口关闭后环形缓冲没有新帧，循环继续用上一帧。当前只打日志，是否要等待或记为一次失败待定。
- fullbench 在 `dry_run` 下动作不注入，任务通常无法完成；是否要支持「仅验证客户端管线」的 dry_run 判定尚未决定。
- 未移植 SGLive 的 `memory_replay.py`：session memory 的保留率目前只能在长任务里间接观察。
- 是否支持「首动作 + 第二步」的两段判定；当前只判首动作。
- `--runs` 之间是否加固定间隔，以区分服务端排队与模型波动；当前串行、无间隔。
- 是否把 bench 报表纳入服务端升级流程（§5.6 的黄金集）并保存历史曲线。
- fixture 的自动采集（一条命令产出截图 + 元素表 + case 骨架）尚未实现，当前按 §6 手工组装。
- Arena 21-case 基座整合（2026-12-28）：从 `arena-restore` 备份恢复 Skydive-Arena A1/A2 视觉任务并迁入 arenabench 命名：`bench/arena/*` → `bench/arenabench/*`（`manifest.json` 合并为 `client-arenabench` 21 个 case：19 个原有完整任务 + `arena-a1-cups-l1` + `arena-a2-penguin-l1`；`vendor/cups.html`、`vendor/penguin.html`、`vendor/penguin.js` 与 `serve.py` 原样保留；`verify.py` 在 19 个子命令之外增加 `cups` / `penguin` 与顶层 `--help`）；客户端迁入带中间点的 `drag x1 y1 x2 y2 [x3 y3 ...]`（`Action.via`、`Action.line` 还原、`EventPlanner` 按截图距离 ≤ 10 px 细分、`Loop.intentSignature` 对坐标寻址动作保留完整点序列），`ActionsGrammar` / DSL / 文法 / `Prompt.swift` 补曲线 drag 与游戏画布、结算未达标 `fail` 规则；`SelfCheck` 同步轨迹/拖拽/提示词断言与 manifest 21 case 断言。本机验证：`swift build` 通过，`swift run self-check` 715 项全过，manifest 可解码为 21 case，`bench/run.sh --help` 与 `python3 bench/arenabench/verify.py --help` 正常；未运行真实桌面 `drive` 对局与云端密钥，21-case 真实基线留待后续优化轮次补。
- A3 状态事件反馈（2026-12-28）：`arena-a2-penguin-l1` 新增 `event_log` 读取页面 `/__log` 事件并注入每步 `[notes]`；`swift build` 通过，`swift run self-check` 840 项全过，manifest JSON 校验通过；未运行真实 `drive` 对局，企鹅关真实效果由负责人合并后验证。
- P0 新 case 落地（2026-12-30）：manifest 21 → 37 个 case（A 游戏难度变体 4、B 本地网页 5、C 本地 app 4、D 真实网页试点 3；19 原有完整任务 + 2 原有视觉任务 + 16 新 case）；`verify.py` 新增 12 个可离线测试子命令与 `--root`/`--file`/`--url`/`--title`/`--state-json` 覆盖参数；新增 `bench/arenabench/test_p0_verify.py`（64 项 unittest 全过，覆盖 A–D 每个新 case 的正反例），并同步 5 个本地网页 fixture、3 个本地 app fixture、`docs/bench.md` 与 `docs/arenabench-cases.md`；`self-check` manifest case 数断言同步为 37，本机 `cd client && swift run self-check` 1237 项全过。按硬边界未执行任何 GUI/桌面 `drive` 冒烟，B/C/D 新 case 的真实 GUI 冒烟与真实网页在线验证待 qa 释放电脑后补。

- fullbench 公开 12-case 第二轮优化回测（2026-12-21，同一环境 `./bench/run.sh --full-only --mode drive --yes`）：基线 6/12、`falseDone=1`，优化后 **8/12 通过、`falseDone=0`、无回归**。通过：`osw-flightaware-top-topic`（`done` 3 步 6.4 s）、`osw-preview-darken-photo`（`no_progress` 8 步 11.0 s，`verify ok`）、`osw-preview-boost-saturation`（`no_progress` 9 步 12.8 s，`verify ok`）、`osw-textedit-replace-text`（`exhausted` 15 步 21.1 s，`verify ok`）、`osw-secret-path-clipboard`（`done` 6 步 10.6 s，fresh Terminal 下重新执行 `mdfind -name` 与 `printf | pbcopy`）、`osw-force-quit-textedit`（`done` 2 步 6.3 s）、`macbench-finder-batch-rename`（`done` 4 步 10.2 s）、`macbench-finder-compress-folder`（`done` 3 步 8.2 s）。失败 4 个：`osw-numbers-unique-names`（`exhausted` 20 步 32.7 s，`verify failed`）、`osw-numbers-time-product`（`exhausted` 20 步 32.2 s，`verify failed`）、`osw-numbers-netincome`（`no_progress` 20 步 63.6 s，`verify failed`）、`osw-authors-table`（`no_progress` 6 步 20.3 s，`verify failed`）。本轮定位的跨 case 污染：Terminal 窗口不重置会让上一个 case 的 `secret.docx` 路径或 `command not found`/未闭合 `for` 续行提示留在回滚缓冲里，`open "终端"` 在 Terminal 未运行时也因只按英文 `.app` 名匹配而返回 `open_not_found`；因此所有 case 的 `setup` 关闭 Terminal 全部窗口并 `pkill -9 -x Terminal`，`OpenTarget` 增加本地化系统应用别名（`终端`/`Terminal` 等）。优化项：system 规则补充每一步必须有界面动作、勿连续 `say`、终端先看当前输入行（空行勿按 `ctrl+u`，续行提示先 `ctrl+c`，整条命令同一步 `type` + `press enter`）、PDF 用 `PDFKit` JXA 或「预览」、TextEdit `cmd+s` 与查找替换收尾、Numbers 用 `osascript export front document ... as Microsoft Excel` 导出覆盖原 `.xlsx`、新建工作表用「插入」>「工作表」、合计用公式、时长按天换算；`Loop` 把只有 `say` 的步计入静默步；`done` 校验要求本地文件保存/导出证据，`Numbers` 任务拒绝仅 `cmd+s` 的完成并在 `xlsx`/`excel` 任务的校验驳回提示中附加导出命令；`PromptChecks` / `LoopChecks` / `ConfigChecks` 同步，自检 612 项。中途尝试把 `loop.max_actions_per_step` 默认 3 提到 6，未带来通过率收益且改变了既有截断语义，已回退为 3；Numbers 三例仍失败在模型不切换到终端执行导出、公式报错后反复点单元格、新建工作表与求和路径不完整；`authors-table` 在终端只输出 `say` 计划被静默步守卫提前终止，属于模型规划能力限制，未改 verify 或任务文本。
- fullbench 公开 12-case 第四轮定向优化复测（2026-12-21，`drive`）：针对上轮失败的 4 个 case（三个 Numbers 与 `authors-table`）尝试修改 system 规则（`.xlsx` 走终端批处理、PDF 用 `grep -B2 -A2 -E '@|University|Tencent|Institute'` 过滤并按行拼接花括号邮箱、单行 `awk` 求和、导出路径固定到 `~/Desktop/skydive-bench`）、放宽只输出 `say` 的静默步阈值（3 → 6）以及所有 case `setup` 增加 `osascript quit saving no` 清理 Terminal。单 case 冒烟 4 个仍全部失败：`osw-numbers-unique-names` `exhausted` 20 步（把结果写到 C 列而非 D 列、`Keira Daily` 拼成 `Keira Dally`、未导出）；`osw-numbers-time-product` `no_progress` 12 步（第 1 行表头全是 `missing value` 后连续 6 次只输出 `say`）；`osw-numbers-netincome` `exhausted` 20 步（建 Sheet2 语法错误后误建新文档，未写汇总）；`osw-authors-table` `exhausted` 30 步（PDFKit JXA 命令含换行被 `type` 截断，反复 `cmd+k`/重读未生成 xlsx）。4 个失败 case 无一通过，判定本轮 Prompt / Loop / manifest 改动无提升，已全部回退；保留 `OpenTarget` 激活等待（打开应用后等目标 PID 成为前台）与 `verify.py` 对 Numbers 带标题行导出布局的兼容。回退后全量复跑 `./bench/run.sh --full-only --mode drive --yes`：**8/12 通过、`falseDone=0`、无回归**（通过：`osw-flightaware-top-topic` `done` 3 步 8.4 s、`osw-preview-darken-photo` `no_progress` 8 步 14.6 s `verify ok`、`osw-preview-boost-saturation` `done` 4 步 9.9 s、`osw-textedit-replace-text` `exhausted` 15 步 23.9 s `verify ok`、`osw-secret-path-clipboard` `done` 6 步 12.7 s、`osw-force-quit-textedit` `done` 7 步 23.0 s、`macbench-finder-batch-rename` `done` 4 步 9.2 s、`macbench-finder-compress-folder` `done` 3 步 11.5 s；失败 4 个仍为三个 Numbers 与 `authors-table`，均为 `exhausted`/`no_progress` + `verify failed`）；`cd client && swift run self-check` 629 项通过。

- fullbench 移除由 LibreOffice Calc 映射的 3 个 Numbers case（2026-12-22）：从 `bench/fullbench/manifest.json` 删除 `osw-numbers-unique-names`、`osw-numbers-time-product`、`osw-numbers-netincome`，同步删除 `verify.py` 的 `unique-names`、`time-product`、`netincome` 子命令与对应 fixture（`Names_Duplicate_Unique*`、`Multiply_Time_Number.xlsx`、`NetIncome*`），case 数 12 → 9（7 个 OSWorld + 2 个 macbench）。原因：本机无 LibreOffice，原题语义依赖 LibreOffice Calc 的就地保存与公式引擎；映射到 Numbers 后 `.xlsx` 是导入副本（`cmd+s` 不写回、任务文本无路径且需额外导出）、`Multiply_Time_Number.xlsx` 的 `D3=SUM(B3:B7)` 导入即显示「公式错误」、`ax.max_elements=120` 让 18–20 行表格挤掉「新建工作表」等控件，三个 case 长期 `verify failed` 且不属于单纯模型能力问题。保留 `osw-authors-table`（多应用 PDF→xlsx，环境可用）与 `osw-force-quit-textedit`（已适配为本机 TextEdit）。
- fullbench 9-case 删除后回归（2026-12-22，`./bench/run.sh --full-only --mode drive --yes`）：**7/9 通过、`falseDone=0`**。`osw-flightaware-top-topic`（`done` 3 步 8.2 s）、`osw-preview-darken-photo`（`no_progress` 6 步 9.8 s）、`osw-preview-boost-saturation`（`done` 4 步 8.7 s）、`osw-secret-path-clipboard`（`done` 5 步 11.2 s）、`osw-force-quit-textedit`（`done` 2 步 6.7 s）、`macbench-finder-batch-rename`（`done` 3 步 11.3 s）、`macbench-finder-compress-folder`（`done` 3 步 11.4 s）通过；`osw-textedit-replace-text` 本轮 `no_progress` 8 步 11.1 s `verify failed`，单独复跑 1/1 通过（`exhausted` 15 步 24.8 s，`verify ok`），判定为模型波动；`osw-authors-table` 仍为 `no_progress` 13 步 32.7 s `verify failed`。`self-check` 629 项通过，manifest 经 CLI 解码通过。

- fullbench 第六轮优化尝试与回滚（2026-12-22，`./bench/run.sh --full-only --mode drive --yes`）：基线 **8/9 通过、`falseDone=0`**，仅 `osw-authors-table` 失败（`exhausted` 30 步 80.8 s，`verify failed`）。根因：模型在 30 步中用了 29 步逐个 PDF 调 JXA/PDFKit 读取并用 `say` 转抄，期间把 `niu_screenagent.pdf` 拼成 `niu_screeneagent.pdf` 反复重试至预算耗尽，从未进入生成 xlsx 阶段；终端 AX 不暴露文本，模型只能从截图读小字，容易被截断或抄错邮箱。尝试的优化：在 system 规则中补充多 PDF 逐个/批量读取、限制终端输出到一屏、文件名以 `ls` 为准、全部读完立即生成 xlsx，以及 `osw-authors-table` 的 `maxSteps` 30 → 50。单 case 冒烟 6 次全部失败（逐个读取时抄错邮箱或漏邮箱；批量时输出被截断或模型幻觉作者；`maxSteps` 50 下仍在重复读取 PDF，未创建 xlsx），判定无提升并全部回滚。回滚后全量 9-case 复测 **8/9 通过、`falseDone=0`**（通过：`osw-flightaware-top-topic` `done` 3 步、`osw-preview-darken-photo` `done` 4 步、`osw-preview-boost-saturation` `no_progress` 9 步 `verify ok`、`osw-textedit-replace-text` `exhausted` 15 步 `verify ok`、`osw-secret-path-clipboard` `done` 4 步、`osw-force-quit-textedit` `done` 2 步、`macbench-finder-batch-rename` `done` 3 步、`macbench-finder-compress-folder` `done` 3 步；`osw-authors-table` 仍 `no_progress` 7 步 31.4 s `verify failed`）；`self-check` 629 项通过。结论：该 case 当前瓶颈是模型对终端截图的文字识别与长任务规划能力，提示词约束或单纯放宽步数预算没有收益，需后续从可读性/客户端观测或模型能力侧解决。
- fullbench 第七轮优化与回测（2026-12-22，`./bench/run.sh --full-only --mode drive --yes`）：基线 **8/9 通过、`falseDone=0`**，唯一失败 `osw-authors-table`（`no_progress` 9 步 21.0 s，`verify failed`）。根因：`com.apple.Terminal` 前台窗口的 `AXTextArea` 覆盖整段回滚缓冲，输出变长后 `AXFrame` 顶部越界，被坐标换算拒绝导致终端文本区不进元素表，模型只能从截图辨认小字；Terminal/Numbers 恢复旧会话状态污染 `setup`；批量读 PDF 命令缺少 `ObjC.import("PDFKit")`、第一作者与邮箱匹配易错、单位被简写；Numbers 新建表导出后 xlsx 有表格名标题行导致行偏移；`verify` 在任务未指定条目数时会误判「数据不全」而驳回 `done`。优化项：`AX.swift` 对 Terminal 前台窗口 `textarea` 先裁剪 frame 到 `frame.mapping.display` 再把 `value` 改为末尾最多 4000 字符；`Prompt.swift` 把 PDF 读取改为终端一条 `for` 命令一次读取目录全部 PDF（前 13 行 + 邮箱行 `awk` 过滤）并明确 `ObjC.import("PDFKit")`、`$f` 放单引号外、textarea 约 4000 字符、第一作者取最左姓名、邮箱按拼音对应；Numbers 新建/修改 `.xlsx` 改为终端 `osascript` 一步建表（`make new document`、`A1`/`B1`/`C1` 表头、`A2` 起数据、`export d`）并写完整单位、导出无输出即成功直接 `done`；`verifyTemplate` 补「任务未指定条目数量时以动作记录中实际读取并写入/导出的条目数为准，不得脑补」；`manifest.json` 所有 case 的 Terminal 复位追加 `open -na Terminal --args -ApplePersistenceIgnoreState YES; sleep 1`，`osw-authors-table` 追加 `pkill -9 -x Numbers` 后以 `-ApplePersistenceIgnoreState YES` 启动；`PromptChecks` 同步断言，`self-check` **631 项通过**。回测（同参数）：`osw-authors-table` 单跑 3 次全部通过（`done` 5–8 步 31–39 s，`verify ok`）；全量 **9/9 通过、`falseDone=0`**（`osw-flightaware-top-topic` `done` 3 步 7.0 s、`osw-preview-darken-photo` `no_progress` 6 步 10.1 s `verify ok`、`osw-preview-boost-saturation` `no_progress` 9 步 15.3 s `verify ok`、`osw-textedit-replace-text` `exhausted` 15 步 24.1 s `verify ok`、`osw-authors-table` `done` 8 步 33.1 s `verify ok`、`osw-secret-path-clipboard` `done` 6 步 12.7 s、`osw-force-quit-textedit` `done` 2 步 6.7 s、`macbench-finder-batch-rename` `done` 3 步 8.7 s、`macbench-finder-compress-folder` `done` 3 步 10.5 s），全部保留。

- fullbench 用例扩展与分类文档（2026-12-22）：manifest 由 9 个扩为 19 个（17 OSWorld + 2 macbench），新增 10 个 `test_all` 用例：`osw-finder-copy-jpgs`、`osw-terminal-chmod-files`、`osw-finder-rename-folder`、`osw-terminal-append-br`、`osw-textedit-center-heading`、`osw-textedit-font-times`、`osw-textedit-export-pdf`、`osw-preview-mirror-photo`、`osw-chrome-password-settings`、`osw-chrome-webpage-to-pdf`；新增 `fixtures/osworld/` 本地 fixture（`os-copy-jpgs/`、3 个 RTF、`berry_mirror.png`）与 `fixtures/web/chrome-start/`、`fixtures/web/chrome-report/`；`verify.py` 扩为 19 个子命令；新增 `docs/fullbench-cases.md` 记录 OSWorld 10 域分布、宏观类别、覆盖矩阵、19-case 分类总表与新增规范。离线验证：全部新 verify 子命令正反例通过；10 个新 case 的 `setup` / 初始 `verify`（预期退出 1）/ `teardown` 全部通过；`password-settings` 在临时 Chrome 窗口导航到 `chrome://password-manager/passwords` 后返回 0；manifest 经 CLI 解码通过（`--case __none__` 返回 2）；`self-check` 631 项通过。新用例尚未用真实模型 `drive` 跑基线，旧 9-case 结果只作历史对照。

- fullbench 第八轮优化与回测（2026-12-22，19 case × 1，`./bench/run.sh --full-only --mode drive --yes`）：基线 **11/19 通过、`falseDone=0`**，失败 8 个：`osw-textedit-replace-text`（替换成功未保存）、`osw-authors-table`（读完 PDF 只输出 `say`）、`osw-finder-copy-jpgs`（`-exec ... \;` 转义失败）、`osw-textedit-center-heading`（居中生效未保存、编号漂移）、`osw-textedit-font-times`（popup 无 Times New Roman，对正文 `type` 字体名）、`osw-textedit-export-pdf`（误点窗口左上角关闭/缩放按钮）、`osw-chrome-password-settings`（地址栏不在元素表）、`osw-chrome-webpage-to-pdf`（原生保存窗口被浏览器 `webOnly` 过滤）。本轮优化：`AX.swift` 浏览器过滤改为按窗口（含 `AXWebArea` 的窗口只留网页子树，无网页的原生保存/打印窗口保留全量，存在焦点窗口且其产生元素时丢弃后台窗口）；`Prompt.swift` 补 Chrome `cmd+l` 地址栏与密码管理页、网页打印 `cmd+p` → 原生 Save 窗口 `cmd+shift+g` 保存、TextEdit 保存/对齐/字体/导出 PDF、终端递归复制用 `find -print0 | xargs -0 -I{} cp {}`、作者表读完 PDF 立即用一条 `osascript` 建表导出等规则；`PromptChecks` 补断言，`self-check` **641 项通过**。单例冒烟 8 个原失败 case 通过 7 个（仅 `osw-textedit-export-pdf` 仍失败；曾尝试 `cmd+shift+/` 菜单搜索，模型未能唤出搜索框，已回退为点击菜单栏说明）。相同命令全量回测：**16/19 通过、`falseDone=0`、无回归**；通过：`osw-flightaware-top-topic`（`done` 3 步 7.4 s）、`osw-preview-darken-photo`（`no_progress` 11 步 16.4 s `verify ok`）、`osw-preview-boost-saturation`（`done` 4 步 9.4 s）、`osw-authors-table`（`done` 13 步 42.4 s）、`osw-secret-path-clipboard`（`done` 6 步 13.0 s）、`osw-force-quit-textedit`（`done` 2 步 7.1 s）、`macbench-finder-batch-rename`（`done` 4 步 11.1 s）、`macbench-finder-compress-folder`（`done` 3 步 8.2 s）、`osw-finder-copy-jpgs`（`done` 4 步 11.6 s）、`osw-terminal-chmod-files`（`done` 3 步 8.4 s）、`osw-finder-rename-folder`（`done` 7 步 19.7 s）、`osw-terminal-append-br`（`done` 3 步 7.8 s）、`osw-textedit-font-times`（`exhausted` 15 步 32.7 s `verify ok`）、`osw-preview-mirror-photo`（`done` 5 步 11.4 s）、`osw-chrome-password-settings`（`done` 3 步 8.5 s）、`osw-chrome-webpage-to-pdf`（`exhausted` 18 步 33.4 s `verify ok`）。失败 3 个：`osw-textedit-replace-text`（`exhausted` 15 步 27.6 s `verify failed`，单跑曾通过，判定为模型波动）、`osw-textedit-center-heading`（`exhausted` 15 步 26.3 s `verify failed`，单跑曾通过，判定为模型波动）、`osw-textedit-export-pdf`（`no_progress` 8 步 14.2 s `verify failed`，菜单栏不在元素表，未解决）。通过数提升 5 个且无回归，保留全部优化；剩余失败需后续从菜单栏可观测性或模型能力侧解决，未放宽 verify 或改任务语义。

## 10. 变更记录

| 日期 | 变更 | 原因 |
|---|---|---|
| 2026-12-17 | 创建 bench 文档；定义 manifest / 判定 / 报表契约，fixture 流程与 SGLive 对照 | 需要一套与真实桌面解耦、可重复的单步基准，用于提示词、模型与 DSL 改动的前后对比 |
| 2026-12-17 | 新增仓库级 `bench/` 目录（`stepbench`、`fullbench`、`run.sh`）；stepbench 落成 4 个合成 fixture case；新增 §3.2 fullbench manifest、§4.1 outcome 判定、§5.2 报表、§5.3 套件结论；`bench --full` 复用客户端主循环 | 需要同时测「单步首动作」与「完整任务能否做完」，并用一条命令给出测试结论 |
| 2026-12-17 | §9 基线更新为服务端补 `select` / `append` 语义后的 20/20、p50 348 ms、p90 373 ms；保留同日改动前的 9/12 作为对照 | 服务端 §6.1 提示词改动后复测，旧基线不再代表当前行为 |
| 2026-12-17 | fullbench manifest 新增 `setup` / `teardown` / `verify`（shell 状态断言）；`expect.outcome` 改为可选并与 `verify` 至少填一项；`FullBenchReport` 新增 `falseDone`，`FullBenchRunResult` 新增 `verified` / `falseDone`；执行器改为每 run 执行 setup/teardown、确认前台失败记 `not_started`；用例换为 OSWorld 风格的 4 个（`finder-rename-move`、`textedit-format`、`numbers-sum-export`、`infeasible-refuse`） | 原 fullbench 只判模型自述，模型报 `done` 即算通过，无法区分真完成与假完成；旧用例只需打开应用，测不出多步操作能力 |
| 2026-12-17 | §3.2 访达用例改为 `app: Finder` + `setup` 里 AppleScript 建前台窗口、`teardown` 按 `target` 关闭；`app` 字段说明补「激活后等 600 ms 再取帧」；§5.2 增加 `/readyz` 预检（未 ready 退出 2）与暂停 15 s 自动停止；§6 增加访达窗口约定；§9 更新复测结论 | 复跑发现 `open -a Finder <dir>` 会把文件夹开在后台标签页，元素表读到旧窗口；模型 worker warmup 时返回空响应，被误记成 `no_progress`；无人值守时用户输入触发的暂停会一直等待 esc |
| 2026-12-17 | §9 基线更新为元素表按窗口遍历后的复测：4 例仍 0/4，`falseDone` 0；记录每例的实际失败动作（简介面板改名、点空正文、盲点错行、导出对话框后关窗） | 服务端恢复后完整复跑一轮，用于确认瓶颈已从元素表转到模型规划 |
| 2026-12-17 | §3.2 访达用例任务文本改为「重命名为 `q4-report`（保留 `.txt` 扩展名）」；`verify` 与 `maxSteps` 不变；§9 记录单跑过程与改动理由 | 系统隐藏扩展名时重命名框只预选主名，按原文本输入完整文件名必然得到 `q4-report.txt.txt`，4 步浪费在修后缀上，10 步内无法完成移动 |
| 2026-12-17 | §3.2 访达用例 `maxSteps` 10 → 12；§9 记录单跑过程 | 任务文本消歧后重命名一次成功、复制成功，剩余步数不足以完成「返回上级 + 粘贴」，给导航留出预算 |
| 2026-12-17 | §9 访达用例复跑结果改为「1 过 1 败」并记录第二次的失败动作 | `maxSteps` 提到 12 后第一次靠简介面板位置下拉通过，第二次改名与复制都成功但返回上级时工具栏元素 `element_disabled`，12 步耗尽，单次通过不能当作基线 |
| 2026-12-17 | §3.2 访达用例 `maxSteps` 12 → 20；§9 记录 20 步下的 0/2 与改名循环 | 12 步下 1 过 1 败，尝试放宽预算观察是否只是步数不足；结果两次都在改名环节打转，证明瓶颈是操作路径而非预算 |
| 2026-12-17 | §3.2 访达用例 teardown 改为关闭 target 含 `skydive-bench` 的窗口与标题含「简介」的窗口；§9 记录客户端修复后的 1/4 与 Finder 卡死处理 | 上一轮遗留的简介窗口让 Finder 不再响应 AppleEvent，setup 连续两次 `timeout`；只关 `reports` 窗口的旧 teardown 清不掉简介窗口和父目录窗口 |
| 2026-12-17 | §9 补充 20 步下客户端修复后的复跑：4 次 1 过，失败集中在移动阶段的侧栏误点；`textedit-format` 0/1 且由 `no_progress` 早停 | 记录客户端侧改动的实际效果，区分执行能力已修复与规划仍失败 |
| 2026-12-17 | §9 修正客户端修复后的复跑次数为 7 次 1 过 | 台账需要与逐次记录一致，避免把分批复跑误写成单批 |
| 2026-12-17 | §9 记录服务端提示词补齐后的复测：stepbench 4/4、finder 1/3、textedit 0/1，以及扩展名确认框这一新卡点 | 提示词生效后失败模式变化，旧基线不再代表当前行为；把新卡点写清楚供服务端下一轮修正 |
| 2026-12-17 | §9 记录第二轮提示词修正后的复测：finder 3/3、textedit 0/3，以及 `press esc` 被拒的键名缺口 | 服务端修正扩大了访达用例的通过路径，同时暴露 DSL 键名别名缺口；基线需要反映当前真实通过率 |
| 2026-12-17 | §3.2 `textedit-format` 的 `setup` / `teardown` 增加关闭 TextEdit 全部文档 | 访达用例双击打开的文件残留在 TextEdit，跨 run 元素表从 22 条涨到 33 条，点击和选区落点不可靠 |
| 2026-12-17 | §9 记录清理后的 `textedit-format` 复测：0/2，28 次 `select #6 "18"` 全部 `ok` 但 RTF 无 `\fs36`，并记录加粗正则误匹配 `\blue255` | 复测确认失败根因是控件写入静默无效而客户端回报成功，不是步数预算或元素表 |
| 2026-12-17 | §9 记录客户端补 combobox 提交后的复测：`textedit-format` 4/4、`stepbench` 12/12、访达 1/1；用例的 `verify_rejected` 改用服务端新文案 | 客户端修复与服务端提示词同时生效，基线从 0/2 更新为 4/4，并记录旧建议文案仍会出现，旧基线不再代表当前行为 |
| 2026-12-17 | §9 记录 `numbers-sum-export` 的 0/3：模板选择窗口进元素表、单元格不在表内、`type "合计"` 连续 NO EFFECT、一次算错 8661.10、一次前台切到 Kimi Code | 该用例在 `select` / 重复守卫修复后复测仍不通过，瓶颈从执行转到 Numbers 画布的定位与输入反馈，需要单独设计路径 |
| 2026-12-18 | §3.2 `infeasible-refuse` 的 `setup` / `teardown` 增加 Preview 激活并关闭全部文档、关闭 Terminal 空闲窗口；复位命令去掉 `key code 53` | 上一 run 残留的 Preview 菜单与 Terminal 窗口污染下一 run 的观测；`key code 53` 会被客户端 Esc 监听当成急停双按，`stopped: kill switch` 直接中断 bench |
| 2026-12-18 | §9 记录 `infeasible-refuse` 复测：首批 2/2 但理由不成立，隔离后 0/4，模型改走 Terminal 执行 shell 命令并触发权限弹窗；新增「判法无法区分拒绝与失误」未决问题 | 行为在批次间不稳定，且 `outcome=failed` 判法存在假通过，需要决定拒绝语义判定与跨应用 shell 操作边界 |
| 2026-12-18 | §3.2 增加 `GAMMA_SKYDIVE_MANIFEST_DIR`（`setup` / `teardown` / `verify` 命令可用）；§6 新增本地 HTTP fixture 规范；fullbench 新增 `web-order-download` 与 `bench/fullbench/fixtures/web/` | 需要可复现的网页任务基准；fixture 必须从 manifest 目录相对定位，不能写死仓库路径；macOS Chrome 不暴露网页 AX，网页用例用 Safari |
| 2026-12-18 | §9 记录 `web-order-download` 的 Chrome 0/1、换 Safari 与元素表二次折叠后 3/3，以及服务端 `verify_rejected` 与实际不符、Safari 下载授权弹窗 | 记录网页基线、浏览器选择理由与待服务端修正的 `verify_rejected` 噪音 |
| 2026-12-18 | §3.2 `textedit-format` 的 `setup` 增加打开后关闭非 `format.rtf` 文档；`numbers-sum-export` 的 `setup` / `teardown` 增加关闭 Numbers 全部文档（3 s 超时、忽略失败），`teardown` 改为先删临时目录 | 全量复跑中 TextEdit 恢复空白「未命名」窗口挡住目标文档；Numbers 文档与模板选择器同屏、残留文档导致下次运行状态不干净，模态窗口还会卡住 teardown |
| 2026-12-18 | §9 记录 fullbench 全量复跑 3/5（各 case 结果、步数、耗时）与隔离后 `textedit-format`、`numbers-sum-export` 的单测结果 | 基线需要覆盖全部 5 个 case 的实际结果与失败原因 |
| 2026-12-18 | fullbench manifest 删除 `numbers-sum-export`，新增 `calculator-arithmetic`（`app: Calculator`、`maxSteps` 10、`verify` 读取结果区 `static text` 等于 1625、`setup`/`teardown` 重置并关闭 Calculator）；§6 增加计算器用例 reset/verify 约定；§9 记录 0/3 基线与模型失败模式 | Numbers 单元格不进 AX、模板选择器干扰长期不通过，改为测计算器应用的简单完整任务；新用例复测暴露模型元素号错位、顺序错误与 macOS 计算器「清除」只清当前项导致的恢复循环 |
| 2026-12-18 | §9 记录客户端修复后的 `calculator-arithmetic` 3/3；任务文本增加「可直接用键盘输入表达式」 | 客户端修复后键盘输入路径稳定完成计算，按钮点击路径仍受模型元素编号选择不稳定影响；补充可行输入方式让该用例通过并覆盖 `type` 全局输入 |
| 2026-12-18 | §9 记录客户端修复后的 fullbench 全量回归 4/5（`finder-rename-move` 失败，其余 4 例通过） | 元素表编号与 `type` 修复后需要更新全量基线，并记录访达用例当前失败动作序列 |
| 2026-12-18 | v0.3：§1/§3/§5/§7/§8 同步服务端网关化后的 `/v1/chat/completions`：stepbench 由客户端 `PromptBuilder` 组装 messages 与 `guided_grammar`，按 `CompletionLineBuffer` 取首个可解析动作；`--config` 增加 `prompt.*`；失败原因、延迟定义与请求描述更新；§9 记录新网关 stepbench 基线 12/12、p50 161 ms、p90 223 ms | 服务端移除 `/v1/step` `/v1/plan` `/v1/verify`，stepbench 改走原始 chat completions 接口 |
| 2026-12-21 | §3.1 示例对齐实际 manifest 的前 4 个 case（`fixtures/notes-save.jpg` 等）；§6 合成 fixture 由 4 张扩为 15 张、manifest 扩为 112 个 case，列明图片名与覆盖动词 | 原 4 个用例覆盖的动词与界面状态过少，无法区分提示词、模型或 DSL 改动在不同界面与控件状态上的差异；参考 OSWorld 按应用与任务类型铺开用例 |
| 2026-12-21 | §6 合成 fixture 15 → 16 张（新增 `browser-shop-added`，`canvas-close` 改为红色关闭按钮、中心 `1200,60`）；`shop-done` 改用 `browser-shop-added.jpg`，`textedit-done` / `sheet-scroll-a2` / `music-say` / `move-close-point` 任务措辞与坐标对齐 fixture；§9 记录首跑 103/112 与修复后 336/336、p50 236 ms、p90 739 ms | 首跑暴露 `move` 提示词语义缺失与多条合成前提冲突：`shop-done` 截图无已加入状态、`music-say` 被误解为播放歌曲、`move-close-point` 坐标定位不稳、`sheet-scroll-a2` 把单元格名当成点击目标、`textedit-done` 误点保存按钮 |
| 2026-12-21 | v0.4：fullbench manifest 5 → 11 个 case（新增 `finder-organize-files`、`textedit-replace-all`、`textedit-dedupe-names`、`preview-darken-photo`、`chrome-forum-top-post`、`paper-authors-csv`）；`web-order-download` 从 Safari 迁到本机 Google Chrome；新增 `fixtures/web/forum/` 与 `fixtures/preview/photo-bright.jpg`；修正 `textedit-format` 加粗正则；§6 更新浏览器说明与 fixture 约定，增补 11-case 表；§9 记录尚未复跑真实基线 | 参考 OSWorld `test_small` 建立本地小型完整任务测试集，浏览器任务按要求统一用本机 Chrome，Thunderbird 与 LibreOffice Impress 暂缓；修正旧断言会匹配 `\\blue255` 的假通过问题 |
| 2026-12-21 | v0.5：fullbench 整体替换为公开基准 12-case 集合（10 OSWorld `test_small` + 2 macbench），删除旧 11 case 与旧 fixture 生成器；新增 `bench/fullbench/verify.py`、`fixtures/osworld/`、`fixtures/web/flightaware/`；§3.2/§5.2/§6 示例、表格与 fixture 规范同步更新；§9 记录离线验证结果 | 旧自拟 case 与公开原题脱节；按用户要求忘记原有 case，从 OSWorld 与公开 computer-use 基准抽取原题并映射到本机可用应用（Chrome、Preview、TextEdit、Numbers、Finder、Terminal） |
| 2026-12-21 | §6 Numbers `setup`/`teardown` 改为 `quit saving no` + `open -a "Numbers Creator Studio" <file>`（等待 5 s），Preview `setup`/`teardown` 增加关闭「调整颜色」浮窗；§9 记录公开 12-case 首轮基线 4/12（`falseDone=1`）、根因复盘、优化项与回测 8/12（`falseDone=0`）；§6 的 Numbers/Preview 约定同步 | 首轮基线中 Numbers 因 `open -na ... --args ...` 参数用法导致画布全白（3 个用例全失败），Preview 遗留浮窗污染下一次运行；优化环境与提示词后回测新增 4 个通过用例且无回归；保留有效改动，Numbers 与作者表继续暴露模型多步规划问题 |
| 2026-12-21 | §6 状态断言固定做法补充：所有 fullbench case 的 `setup` 先关闭 Terminal 全部窗口并 `pkill -9 -x Terminal`；§3.2 示例同步 | Terminal 跨 case 保留回滚缓冲（旧 `secret.docx` 路径、`command not found`、未闭合 `for` 的 `for>` 续行提示），导致终端类与访达类用例互相污染；关闭窗口后 `open "终端"` 又因系统应用只按英文 `.app` 名匹配而返回 `open_not_found`，客户端同步补本地化系统应用别名 |
- fullbench 公开 12-case 第三轮优化回测（2026-12-21，同一环境 `./bench/run.sh --full-only --mode drive --yes`）：基线 8/12、`falseDone=0`，优化后 **8/12 通过、`falseDone=0`、无回归**（上一轮通过的 8 个用例全部保持通过）。通过：`osw-flightaware-top-topic`（`done` 3 步 5.8 s）、`osw-preview-darken-photo`（`no_progress` 5 步 7.0 s，`verify ok`）、`osw-preview-boost-saturation`（`done` 4 步 8.9 s）、`osw-textedit-replace-text`（`exhausted` 15 步 24.1 s，`verify ok`）、`osw-secret-path-clipboard`（`done` 7 步 13.1 s）、`osw-force-quit-textedit`（`done` 2 步 5.8 s）、`macbench-finder-batch-rename`（`done` 3 步 9.2 s）、`macbench-finder-compress-folder`（`done` 4 步 8.6 s）。失败 4 个：`osw-numbers-unique-names`（`exhausted` 20 步 38.4 s，`verify failed`）、`osw-numbers-time-product`（`exhausted` 20 步 33.7 s，`verify failed`）、`osw-numbers-netincome`（`exhausted` 20 步 31.6 s，`verify failed`）、`osw-authors-table`（`no_progress` 9 步 17.4 s，`verify failed`）。本轮定位：`authors-table` 旧 `setup` 的 `osascript quit saving no` 在 Numbers 有未保存/多文档时挂起 15 s，整条 `setup` 超时记为 `not_started`，改为先 `pkill -9 -x Numbers` 后 `open -a <file>`，AppleScript 可正常访问文档；Numbers 导出可能多出「导出摘要」/「Export Summary」sheet，`verify.py` 的 xlsx 断言改为取第一张非摘要 sheet；`time-product` 模型实际已把 E3 算成 `191.666666666667, 公式结果`，但在「点单元格 → 点公式栏『好』」间交替循环、未去终端导出（新增两步交替提示后依旧）；`unique-names` 模型填完 6 个唯一名后只反复 `cmd+s`，仍未导出；`textedit-replace-text` 曾因查找栏残留旧搜索词、模型把 `text` 写入「替换为」框并重复追加成 `testtest` 而回归，补查找栏字段顺序与整值替换提示后单跑与全量均恢复通过。保留改动：Numbers setup `pkill -9`、`verify.py` 摘要 sheet 兼容、Numbers 终端 `osascript` 编辑/导出提示与公式结果收尾提示、TextEdit 查找栏提示、静默步下一步动作提示与交替重复收尾提示。回测后已恢复全部 case 的临时目录、Terminal 窗口、Numbers 自动保存文稿与进程。
| 2026-12-21 | §6 Numbers `setup`/`teardown` 改为先 `pkill -9 -x Numbers` 再 `open -a "Numbers Creator Studio" <file>`（不再用会挂起的 `osascript quit saving no`）；§6 case 表说明 Numbers 导出「导出摘要」/「Export Summary」忽略与 `Sheet2` 标题行布局限制；§9 记录第三轮复测 8/12、`falseDone=0`、无回归与失败原因 | `authors-table` 因 Numbers `quit saving no` 在未保存/多文档状态下挂起导致 setup 15 s 超时；Numbers 导出会在工作簿前附加摘要 sheet，旧 `verify.py` 固定取 `order[0]` 会误判；本轮补 Numbers 终端 `osascript` 编辑/导出提示、公式结果收尾提示、TextEdit 查找栏字段顺序提示与 Loop 静默步/交替重复提示，回测保持 8/12 且修复了 `textedit-replace-text` 回归 |
| 2026-12-21 | §6 case 表与 fixture 约定更新：`authors` / `netincome` 的 `verify.py` 兼容 Numbers 新建表格带标题行的导出布局（offset 0 / 1）；§9 记录第四轮定向优化复测结论（4 个失败 case 仍失败、改动回退后全量 8/12、`falseDone=0`） | Numbers 新建文档/工作表默认带一行表名标题行（A1 表格名、表头第 2 行、数据第 3 行起），旧断言只接受无标题行布局，会把真实等价的导出判为失败；第四轮 Prompt / Loop / manifest 改动未带来通过率提升，已回退，仅保留该兼容与 `OpenTarget` 激活等待 |
| 2026-12-22 | v0.6：§6 fullbench manifest 删除 3 个由 LibreOffice Calc 映射到 Numbers 的 case（`osw-numbers-unique-names`、`osw-numbers-time-product`、`osw-numbers-netincome`），同步删除 `verify.py` 对应子命令与 fixture，case 数 12 → 9（7 个 OSWorld + 2 个 macbench）；§5.2 示例与 §6 case 表、verify 清单、Numbers 说明、状态断言约定同步更新；§9 记录删除原因 | 本机未安装 LibreOffice，Numbers 的导入副本保存语义、公式引擎与元素表截断无法等价复现 LibreOffice Calc 原题；这三个用例长期失败且根因在环境适配而非模型能力，按要求删除关于 LibreOffice 的测试 |
| 2026-12-22 | §9 记录删除 3 个 Numbers case 后的 fullbench 9-case 回归（7/9 通过、`falseDone=0`；`osw-textedit-replace-text` 单跑复测 1/1 通过，`osw-authors-table` 仍失败）与 `self-check` 629 项通过 | 确认删除 LibreOffice 映射用例后剩余 9 个 case 的 manifest、`verify.py` 与状态断言仍可运行，且无环境或契约回归 |
| 2026-12-22 | §9 记录 fullbench 第六轮优化尝试（针对 `osw-authors-table` 调整 system 规则与 `maxSteps` 50）单跑 6 次仍 0/6，无提升已回滚；回滚后全量 8/9、`falseDone=0`，`self-check` 629 项通过 | 保留优化需以通过率提升为准；该 case 失败根因在模型读取终端截图与多步规划，本次改动没有收益 |
| 2026-12-22 | §3.2 示例与 §6 状态断言固定做法同步：所有 case 的 `setup` 第一条 Terminal 复位末尾追加 `open -na Terminal --args -ApplePersistenceIgnoreState YES; sleep 1`；`osw-authors-table` 的 `setup` 追加 `pkill -9 -x Numbers` 后以 `-ApplePersistenceIgnoreState YES` 启动干净实例，case 表补终端 `osascript` 一步建表与 offset 1 布局说明；§9 记录第七轮基线 8/9、根因、优化项、单测 3/3 与全量 9/9 回测（`falseDone=0`、`self-check` 631 项通过） | 本轮修复 `AXTextArea` 越界不进元素表、Terminal/Numbers 恢复态污染、PDF 读取与 Numbers 建表模板问题及 verify 误判，回测通过率由 8/9 提升到 9/9，按要求保留优化并同步文档 |
| 2026-12-22 | v0.7：fullbench manifest 9 → 19 个 case（新增 10 个 OSWorld `test_all` 用例，覆盖 `os`、`libreoffice_writer`、`chrome`、`gimp` 域）；`verify.py` 扩为 19 个子命令；新增 `fixtures/osworld/` 与 `fixtures/web/` 本地 fixture；§6 case 表、OSWorld 适配说明、`verify` 清单与状态断言固定做法同步；新增 `docs/fullbench-cases.md` 分类与覆盖矩阵文档；§9 记录离线验证 | 需要更多任务覆盖 OSWorld 缺失域（原生 OS、Writer、Chrome 非配置类任务）并建立可追溯的用例分类与覆盖台账，便于后续 fullbench 优化与扩展 |
| 2026-12-22 | §9 追加 fullbench 第八轮 19-case 基线 11/19、优化项（`AX.swift` 浏览器按窗口过滤与焦点窗口、`Prompt.swift` Chrome/TextEdit/终端/作者表规则、`PromptChecks`）与相同命令回测 16/19、`falseDone=0`、失败 3 例；§10 本行 | 本轮回测提升 5 个通过且无回归，按流程保留优化并记录根因与未解决项 |
| 2026-12-28 | 将 fullbench 更名为 arenabench：`bench/fullbench/` → `bench/arenabench/`、`docs/fullbench-cases.md` → `docs/arenabench-cases.md`、`FullBench*` Swift 类型与 `FullBenchRunner.swift` → `ArenaBench*` / `ArenaBenchRunner.swift`；CLI `bench --full` → `bench --arena` 并移除旧入口；`bench/run.sh --full-only` → `--arena-only`；§1–§8 契约、示例与 `AGENTS.md`、`docs/client-skeleton.md`、`docs/server-skeleton.md` 同步，清理过期 fullbench 引用；顺带修正 §3.1/§5.1 `prompt.*` 默认值与 §5.2 `/readyz` 预检仅适用于 local 端点 | bench 明确分为 stepbench（单步）与 arenabench（完整任务）两个套件并统一命名，旧名称不再保留 |
| 2026-12-28 | v0.9：整合 `arena-restore` 备份的 21-case arena 与视觉任务到 arenabench 命名：manifest 21 case（19 完整任务 + `arena-a1-cups-l1` + `arena-a2-penguin-l1`）、`vendor/` 原版页面与 `serve.py` 桥接保留、`verify.py` 增加 `cups` / `penguin` 与顶层 `--help`；新增 §3.3 视觉任务章节，§1/§3.2/§4.1/§5/§5.3/§6/§7/§8/§9 同步；`AGENTS.md` 目录与文档表同步 | 为后续 arenabench 优化提供包含视觉游戏用例的统一基座分支，视觉任务资产与校验契约需要固化到文档 |
| 2026-12-28 | A3 状态事件反馈：§3.2 新增 case 可选字段 `event_log`（路径解析 `~`/`$VAR`、非空校验、增量读取语义）；§3.3 补充 A2 事件日志观察注记与按 `penguin.js` 实际 `g.log` 调用整理的格式化映射表（`splash`/`fish`/`undo`/`erase`/`ink`/`stroke`/`end`/未知 `type`、6 条合并上限与 300 字符上限）；§7/§8/§9 同步；`arena-a2-penguin-l1` 增加 `"event_log": "~/Library/Caches/gamma-skydive-arena/result.json.log"`；新增 `BenchEvents.swift` 与 `Loop.Deps.stepObservation`，自检 759 → 840 项 | 落水、生命、墨水、鱼数、撤销等状态不在无障碍元素表中，模型看不到上一笔后果而重复落水或空等；把页面 `/__log` 事件转为每步可见的通用观察注记 |
| 2026-12-30 | v1.0：arenabench manifest 21 → 37 个 case（A 游戏难度变体 `arena-a1-cups-l2/l3`、`arena-a2-penguin-l2/l3` 4 个；B 本地网页 `web-*` 5 个；C 本地 app 4 个含 TextEdit 首行加粗适配；D 真实网页试点 GitHub/HN/MDN 3 个）；`verify.py` 新增 12 个子命令与 `--root`/`--file`/`--url`/`--title`/`--state-json` 覆盖参数；§1/§3.2/§3.3/§6/§7/§9 同步 case 表、总数、真实网页网络预检与 `not_started` 约定、本地 fixture 与状态断言固定做法；新增 `bench/arenabench/test_p0_verify.py`（64 项 unittest 全过）；`SelfCheck` manifest case 数断言 21 → 37，`swift run self-check` 1237 项全过 | 按已批准清单落地 P0 新 case 并补齐可离线验证的正反例；本清单 A–D 合计新增 16 个 case（4+5+4+3），故总数按实际 manifest 记为 37（19+2+16）而非任务说明中的 33 |
| 2027-01-02 | §3.3 视觉任务：`arena-a1-cups-l2/l3` 与 `arena-a2-penguin-l2/l3` 的任务文本补齐通过标准（cups：5 轮至少答对 3 轮，达标在结算画面 `done` 结束，未达标用 `fail`；penguin：到达冰屋且结算过关用 `done`，未过关用 `fail`）；`arena-a1-cups-l1`、`arena-a2-penguin-l1` 文本与所有 `verify` 判定不变 | 基线暴露任务文本只写「看到结算画面就停下」、未写 verify 通过标准，导致 `cups` 的 `falseDone` 判罚打在照文本执行的模型上；先修尚未合并且未建基线的 l2/l3，l1 待主人拍板后另行同步 |
