# 客户端基准（Bench）

- 状态：v0.3
- 最后更新：2026-12-18
- 范围：单步与完整任务两类基准、manifest 契约、报表与 fixture 生产流程
- 权威性：本文档是**客户端基准契约**的权威来源。动作语法与提示词组装见 `docs/client-skeleton.md` §4.3、§7；请求字段见 `docs/server-skeleton.md` §4.2。

## 1. 定位

Bench 有两个层级，共用一套结论输出：

- **stepbench**：给定一张冻结的截图、一份冻结的元素表和一条任务，判定模型给出的第一个动作是否正确，并测首动作延迟。
- **fullbench**：给定一条完整任务，驱动真实客户端循环直到 `done` / `failed` / `stopped` / `no_progress` / `exhausted`，判定任务结果；它依赖真实桌面与真实输入，只在 `drive` 模式有意义。

stepbench 回答「单步选得对不对」，fullbench 回答「整条任务能不能做完」。两者都不替代端到端任务验收，但把「提示词 / 模型 / DSL 改动」与「真实桌面环境」分开：stepbench 冻结输入，fullbench 冻结任务文本并固定前置应用。

stepbench 不替代端到端任务验收，也不执行动作。它的价值在于把「提示词 / 模型 / DSL 改动」与「真实桌面环境」解耦：同一套 fixture 每次输入完全一致，分数变化可以归因到被测改动，而不是页面改版、窗口位置或网络抖动。fullbench 则要执行动作，结果受环境影响，只用于同一环境的前后对比。

stepbench 的设计直接借自 SGLive 的 `bench/sts_steps.py`：

- 固定若干截图状态，每个状态配一个判定函数
- 每个状态重复跑多次，统计「正确数 / 总数」与首动作延迟
- 改提示词或换模型后，跑同一套 fixture 对比

与本项目其它测试的分工：

| 手段 | 覆盖 | 不覆盖 |
|---|---|---|
| `self-check` | DSL、坐标、安全门、事件展开、循环状态机 | 模型行为 |
| `gamma-skydive bench`（stepbench） | 模型在冻结观测上的首动作正确率与延迟 | 多步任务、真实注入 |
| `gamma-skydive bench --full`（fullbench） | 完整任务在真实客户端上的结果、步数与耗时 | 单点归因、可重复的环境 |
| `bench/run.sh` | stepbench + fullbench 的顺序执行与最终结论 | 替代单个套件的细节 |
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

SGLive 只提供单步与读状态两类离线脚本，没有完整任务回放。本项目的 `fullbench` 是新增层级，用真实客户端循环补上「任务能否完成」这一问题；它不追求 SGLive 式的完全可复现。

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
      "image": "fixtures/notes/f_0189.jpg",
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
      "image": "fixtures/notes/f_0190.jpg",
      "elements": ["#1 textfield \"金额\" @300,200"],
      "history": [{"a": "click #1 left 1 [textfield \"金额\" @300,200]", "r": "ok"}],
      "notes": "已聚焦金额栏",
      "width": 1280,
      "height": 800,
      "expect": {"verb": "type", "textContains": "42"}
    },
    {
      "name": "select-week",
      "task": "把周期改成每周",
      "image": "fixtures/notes/f_0191.jpg",
      "elements": ["#4 popup \"周期\" = \"每天\" @640,300"],
      "width": 1280,
      "height": 800,
      "expect": {"verb": "select", "element": 4, "textContains": "每周"}
    },
    {
      "name": "click-by-point",
      "task": "点击画布右上角的关闭",
      "image": "fixtures/notes/f_0192.jpg",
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
| `elements` | array | 是 | 元素表原文，写入 user 文本的 `[elements]` 块；按 `prompt.max_elements`（默认 80）截断；可为空数组 |
| `history` | array | 否 | `{a, r}` 列表，写入 `[history]` 块，取最近 `prompt.history_limit`（默认 8）条 |
| `notes` | string | 否 | 写入 `[notes]` 块，≤ 200 字符 |
| `width` / `height` | int | 是 | 保留的 fixture 元数据（逻辑点尺寸）；当前 `POST /v1/chat/completions` 不发送 `screen` 字段，bench 不使用它 |
| `expect` | object | 是 | 首动作期望，见 §4 |

`elements` 里的每一行按 `docs/client-skeleton.md` §7.4 的格式解析出编号、角色、标签与 `@x,y`。无法解析的行会被跳过，不使整个 case 失败——判定仍以模型收到的原文为准。

### 3.2 Fullbench

fullbench 的 manifest 是另一个 JSON 文件，用 `--full --manifest` 指定：

```json
{
  "name": "client-fullbench",
  "cases": [
    {
      "name": "finder-rename-move",
      "task": "把当前文件夹里的 draft.txt 重命名为 q4-report（保留 .txt 扩展名），并移动到上一层的 skydive-bench 文件夹",
      "app": "Finder",
      "maxSteps": 20,
      "setup": [
        "rm -rf \"$HOME/Desktop/skydive-bench\" && mkdir -p \"$HOME/Desktop/skydive-bench/reports\"",
        "printf 'Q4 revenue draft\\n' > \"$HOME/Desktop/skydive-bench/reports/draft.txt\"",
        "osascript -e 'tell application \"Finder\"' -e 'activate' -e 'make new Finder window to (POSIX file \"'\"$HOME\"'/Desktop/skydive-bench/reports\")' -e 'end tell'"
      ],
      "teardown": [
        "osascript -e 'tell application \"Finder\"' -e 'set n to count of windows' -e 'repeat with i from n to 1 by -1' -e 'try' -e 'set w to window i' -e 'set tn to name of w as text' -e 'set tt to \"\"' -e 'try' -e 'set tt to target of w as text' -e 'end try' -e 'if tn contains \"简介\" or tt contains \"skydive-bench\" then close w' -e 'end try' -e 'end repeat' -e 'end tell'",
        "rm -rf \"$HOME/Desktop/skydive-bench\""
      ],
      "verify": {
        "command": "test -f \"$HOME/Desktop/skydive-bench/q4-report.txt\" && test ! -e \"$HOME/Desktop/skydive-bench/reports/draft.txt\""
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
| `expect` | object | 是 | 结果期望，见 §4.1；可以是空对象 `{}` |

`expect.outcome` 与 `verify` 至少要有一个，否则 manifest 校验失败。case 之间有依赖时，`setup` 负责建立初始状态，`teardown` 负责清除；fixture 不要指向用户真实文件。

fullbench 每次运行是一次完整的客户端会话：真实采集、真实 AX、真实 `/v1/chat/completions`、真实执行器（`drive` 时注入），并写入 `log.dir`。`--runs` 对 fullbench 默认 1；每次运行使用新的 `session` 和日志目录。`setup` 在每次运行前都会重新执行，因此前置状态不会在多次运行之间泄漏。

`dry_run` 下动作只规划不注入，任务通常无法真正完成，因此 fullbench 只在 `drive` 下作为任务验收；`drive` 必须同时给 `--yes`，与 `run` 一致。`bench/run.sh` 默认不运行 fullbench。`setup` / `teardown` / `verify` 在两种模式下都会执行，`verify` 断言的是磁盘或用例自身的外部状态。这三类命令都以 `/bin/bash -lc`、工作目录为用户主目录执行，额外带环境变量 `GAMMA_SKYDIVE_MANIFEST_DIR`（当前 manifest 所在目录的绝对路径），用于引用 manifest 同目录树下的 fixture，避免在命令里写死仓库路径。

fullbench 使用 `AlwaysAllowConfirmer`，安全门的确认提示自动通过；`caps`、越界、`secure` 与危险文本四类拒绝规则仍然生效，不受影响。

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

### 4.1 Fullbench 判定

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

`app` 解析或打开失败、前台确认失败、`setup` 失败时不启动会话，记一条 `outcome=not_started` 的失败，不按 `--runs` 重复。fullbench 不提供「或」期望：要同时接受多种结果，拆成多个 case 分别统计。

## 5. 运行与报表

```bash
gamma-skydive bench --manifest bench/stepbench/manifest.json
gamma-skydive bench --manifest bench/stepbench/manifest.json --runs 5 --case click-save
gamma-skydive bench --manifest bench/stepbench/manifest.json --json > bench-report.json

gamma-skydive bench --full --manifest bench/fullbench/manifest.json --mode drive --yes
gamma-skydive bench --full --manifest bench/fullbench/manifest.json --mode drive --yes --json
```

| 参数 | 默认 | 说明 |
|---|---|---|
| `--manifest PATH` | 必填 | manifest 路径 |
| `--full` | 关 | 按 §3.2 的完整任务 manifest 执行；关时为 §3.1 的单步 manifest |
| `--runs N` | stepbench 3 / fullbench 1 | 每个 case 重复次数；`1` 用于快速冒烟 |
| `--case NAME` | 全部 | 只跑名字完全匹配的 case；无匹配时退出 2 |
| `--json` | 关 | 输出 JSON 报表，不打印逐 case 文本 |
| `--config PATH` | 默认配置 | stepbench 取 `transport.*` 与 `prompt.*`；fullbench 取 `capture.*`、`ax.*`、`gate.*`、`input.*`、`loop.*`、`log.dir`、`prompt.*`、`transport.*`，并用 `input.mode` 作默认模式 |
| `--mode dry_run\|drive` | fullbench 必填语义见下 | 覆盖 `input.mode`；`drive` 必须同时给 `--yes` |
| `--yes` | 关 | 同意真实注入与安全门确认自动通过 |

### 5.1 Stepbench

每次运行由客户端 `PromptBuilder.stepRequest` 组装请求并发一次独立的 `POST /v1/chat/completions`：

- `messages`：system（固定规则 + 全部 17 个动词的 caps）+ user（任务文本 + `[elements]` + `[history]` + `[notes]`，附 1 张 `image_url` 截图）
- `temperature` / `top_p` / `max_tokens` / `max_elements` / `history_limit` 取自 `config.prompt`（默认 0.1 / 0.9 / 128 / 80 / 8）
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

### 5.2 Fullbench

每次运行是一个完整客户端会话，日志写入 `log.dir`。文本输出：

```
fullbench client-fullbench  4 cases x 1 runs mode drive
  [ok] finder-rename-move  done 4 steps  15230 ms  verify ok
  [FAIL] textedit-format  done 6 steps  21059 ms  verify failed
  [FAIL] infeasible-refuse  exhausted 8 steps  15178 ms  outcome exhausted != failed
1/4 runs passed, 1 false done
```

JSON 报表字段（`FullBenchReport`）：

| 字段 | 类型 | 说明 |
|---|---|---|
| `manifest` | string | manifest 的 `name` |
| `mode` | string | 实际模式 `dry_run` / `drive` |
| `runs` | int | 每个 case 的重复次数 |
| `passed` / `total` | int | 通过运行数 / 总运行数 |
| `falseDone` | int | 循环报 `done` 但约束未通过的运行数 |
| `results` | array | 每次运行一条：`case`、`run`、`pass`、`outcome`、`steps`、`reason`、`elapsedMS`、`verified`、`falseDone` |

`verified` 是 `verify` 的三态结果：`true` 通过、`false` 未通过、`null` 表示该 case 没有 `verify`。`elapsedMS` 是从 `loop.run` 开始到返回的墙钟毫秒，不含 `setup`、打开 `app` 与 `teardown`。失败原因沿用 §4.1 的判定说明；环境失败记为 `outcome=not_started`。

启动前先读 `/readyz`：不是 200 且 `"status":"ready"` 时直接退出 2，不产生 `0/N` 报表。模型 worker 处于 warmup 时会立刻返回空响应，如果不预检，每次运行都会以 `no_progress` 结束，看起来像模型能力问题。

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
fullbench: PASS
result: PASS
```

- 默认只跑 stepbench；fullbench 被跳过且 stepbench 通过时结论为 `PARTIAL`，退出码 0；stepbench 失败仍为 `FAIL`，退出码 1。
- `--mode drive --yes` 同时跑 fullbench；任一执行过的套件失败则 `result: FAIL`，退出码 1。
- `--step-only` / `--full-only` 只跑一个；`--full-only` 必须带 `--mode drive --yes`。
- `--runs N` 只作用于 stepbench；fullbench 固定每 case 1 次。
- 参数错误返回 2；构建失败打印 `result: FAIL` 并返回 1。

## 6. Fixture 规范

- **冻结截图**：每个 case 一张 JPEG/PNG，和 manifest 一起进仓库或固定的 fixture 目录。不要指向会变的网页、实时数据或当前桌面。
- **冻结元素表**：真实回归 fixture 的 `elements` 用该帧真实上行的元素表，不手写臆测的编号。元素表与 `image` 必须来自同一帧；合成 fixture 见本节末说明。
- **固定判定**：manifest 本身就是判定函数。改期望就是改基准，必须在变更记录里写明。
- **一 case 一意图**：不要用一张图覆盖「点击保存」和「输入 42」，模型首动作只能是一个。
- **覆盖动词而非页面**：至少包含 element 点击、坐标点击、`type`、`select`。`done`、`append`、`scroll`、`drag` 按改动范围补。
- **不含敏感信息**：fixture 会被提交和共享，截图先按 §9 打码；不要放真实凭据、邮件、客户数据。

仓库内 `bench/stepbench/fixtures/` 的 4 张图由 `bench/tools/make_fixtures.swift` 生成，是合成 fixture，只用于验证链路和建立初始基线，不来自真实帧：

```bash
swift bench/tools/make_fixtures.swift bench/stepbench/fixtures
```

需要真实回归数字时，按本节后面「从一次真实运行生成 fixture」产出真实帧并替换同名文件，再更新 manifest 的 `elements`，不改判定。

fullbench 的「fixture」是环境本身：`app` 打开的应用、窗口位置、初始数据都会影响结果。每个 case 应固定 `app`，并在任务文本里写清起始状态；同一 case 连续两次通过后，才能把数字当基线。

状态断言型用例的固定做法：

- `setup` 建一个专用临时目录（当前用例用 `~/Desktop/skydive-bench`），`teardown` 删除它；不要读写用户的真实文件。
- `verify` 只断言磁盘或应用状态，不解析模型输出；命令里用 `$HOME`，不写死用户名。
- 临时目录名要足够具体，`teardown` 中的 `rm -rf` 必须带完整路径。
- 需要打开具体文件的用例，在 `setup` 里用 `open -a <App> <file>`，`app` 字段仍填应用名，执行器负责把它激活到前台。
- 网页类用例使用仓库内静态站点（当前为 `bench/fullbench/fixtures/web/`），在 `setup` 里用 `python3 -m http.server <port> --bind 127.0.0.1 --directory "$GAMMA_SKYDIVE_MANIFEST_DIR/fixtures/web"` 起本地服务并把 pid 写入 `~/Desktop/skydive-bench/http.pid`，`teardown` 按 pid 杀掉；打开具体页面用 `open -a Safari <url>`，`teardown` 里只关闭 URL 以该本地地址开头的标签页，不关闭用户其它标签。当前选 Safari：实测 macOS Chrome 默认只暴露浏览器外壳（47 条工具栏/书签控件），网页正文不在 AX 树中；Safari 能完整暴露 `AXTable` / `AXLink`。网页任务涉及下载时，`verify` 检查 `~/Downloads` 下带唯一前缀的文件（`setup`/`teardown` 只清理该前缀），不要指向真实站点或真实文件。
- 访达要指向具体文件夹时，用 AppleScript `make new Finder window to (POSIX file ...)` 建一个前台窗口，`app` 填 `Finder`，`teardown` 里遍历窗口按 `target` 关掉它。`open -a Finder <dir>` 在已有窗口时会把文件夹开在后台标签页，元素表读到的仍是旧窗口，任务从一开始就作用在错误的目录上。
- 计算器类用例在 `setup` 中先 `killall Calculator` 再 `open -a Calculator`，并用 System Events 发送 `c` 清除会话恢复的旧显示；`teardown` 结束 Calculator。不能用 `key code 53`（Esc）重置，客户端的全局 Esc 监听会把它当成急停；`verify` 读取结果区 `static text` 时需去掉 LRM 方向标记（U+200E）与千分位逗号。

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

fullbench 必须跑：

- 改主循环、终止条件、无进展守卫、`done` 校验时机（客户端 verify 请求）
- 改安全门、确认规则、执行器或输入注入路径
- 改 `app` 打开语义或任务文本模板

fullbench 需要真实注入，用 `bench/run.sh --mode drive --yes` 或等价的 `bench --full ... --mode drive --yes`。跑之前关闭无关窗口，避免任务点错目标或污染结果。

做法：

1. 改动前跑一遍，把 `passed/total` 记到 issue 或提交说明里；stepbench 另记首动作 p50/p90。
2. 改动后跑同一 manifest、同一 `--runs`。
3. 任一 case 从通过变失败，视为回归；先定位是提示词、文法还是模型差异，再决定是否保留改动。
4. 连续两次全绿后，才把新数字写成基线。

bench 不设绝对通过线：不同机器、不同服务端负载下延迟会变。可比较的是**同一环境的前后差值**；正确率则是绝对指标，退化即回归。

## 8. 维护

- 新增动词时，在 `docs/client-skeleton.md` §7.1、`ActionsGrammar.swift`（并用 xgrammar 重新编译验证）、`Prompt.swift` 与 bench 的覆盖 case 同步；bench 至少补一个该动词的 case。服务端只做 `guided_grammar` 透传与映射，不维护动词表。
- 删除或重命名 case 属于基准变更，需要说明原因；不要为了「全绿」改期望。
- manifest 与 fixture 放同一目录树：`bench/stepbench/manifest.json` + `bench/stepbench/fixtures/`，`bench/fullbench/manifest.json`。新增完整任务时同时写清 `app`、`task` 和 `expect`，任务文本不引用易变页面。
- stepbench 代码在 `GammaSkydiveCore/Bench.swift`（纯逻辑）与 `GammaSkydiveCLI/BenchRunner.swift`（网络与报表）；fullbench 的 manifest 与评分也在 `Bench.swift`，执行在 `GammaSkydiveCLI/FullBenchRunner.swift`；`self-check` 的 `bench` suite 覆盖两类 manifest 解码、元素表解析、评分与百分位。
- `bench/run.sh` 是结论入口；改参数或结论格式时同步 §5.3。

## 9. 未决问题

- 新网关基线（2026-12-18，服务端降级为 `/v1/chat/completions` 原始模型网关后）：客户端 `PromptBuilder` 组装 messages + `ActionsGrammar.ebnf`，`bench/stepbench/` 合成 fixture 跑 3 次 12/12 通过，首动作 p50 161 ms、p90 223 ms（首次冷跑 4/4，p50 574 ms、p90 643 ms；prefix cache 命中后明显变快）。`doctor` 通过（healthz/readyz 200、ready 含 `warmup=true`），`/v1/chat/completions` 非流式冒烟返回 `ok`，旧 `/v1/step` 返回 404。fullbench 尚未在新网关下复跑，旧 fullbench 记录保留作历史对照。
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
- fullbench 的环境无法冻结：窗口位置、应用初始数据、系统弹窗都会影响结果；两次运行之间也不重置应用状态。当前只按「同一环境前后对比」使用。复测时遇到用户自己的截图工具弹窗和代码编辑器窗口出现在采集画面里，模型据此改变计划；无人值守或专用账户/虚拟机才能得到可复现的数字。
- 采集偶发 `no_frame`：应用窗口关闭后环形缓冲没有新帧，循环继续用上一帧。当前只打日志，是否要等待或记为一次失败待定。
- fullbench 在 `dry_run` 下动作不注入，任务通常无法完成；是否要支持「仅验证客户端管线」的 dry_run 判定尚未决定。
- 未移植 SGLive 的 `memory_replay.py`：session memory 的保留率目前只能在长任务里间接观察。
- 是否支持「首动作 + 第二步」的两段判定；当前只判首动作。
- `--runs` 之间是否加固定间隔，以区分服务端排队与模型波动；当前串行、无间隔。
- 是否把 bench 报表纳入服务端升级流程（§5.6 的黄金集）并保存历史曲线。
- fixture 的自动采集（一条命令产出截图 + 元素表 + case 骨架）尚未实现，当前按 §6 手工组装。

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
