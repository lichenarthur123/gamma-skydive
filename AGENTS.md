# AGENTS.md

本文件是 `gamma-skydive` 仓库的协作约定，适用于在本仓库内工作的所有人与代理。

## 项目

桌面 CUA（computer-use agent）：本地客户端负责采集、脱敏、执行与安全，远端服务端提供无状态模型推理。语音与高实时性不在范围内。

| 文档 | 内容 | 权威范围 |
|---|---|---|
| `docs/client-skeleton.md` | 客户端架构、模块、内部接口、动作 DSL、安全门、日志与恢复 | 客户端本地契约 |
| `docs/server-skeleton.md` | 服务端 API、SSE 事件、模型服务、提示词装配、容量与部署 | 跨端 API 契约 |
| `docs/bench.md` | stepbench（单步）与 arenabench（完整任务与视觉游戏）的 manifest、期望、报表与结论契约 | 客户端基准契约 |
| `docs/arenabench-cases.md` | arenabench 用例分类、来源映射、OSWorld 域覆盖矩阵、视觉任务说明与新增用例规范 | 客户端完整任务用例分类 |

## 目录

```
gamma-skydive/
  AGENTS.md
  docs/
    client-skeleton.md
    server-skeleton.md
    bench.md
    arenabench-cases.md
  client/                    # macOS 客户端（Swift Package，macOS 13+）
    Package.swift
    Sources/GammaSkydiveCore/        # 纯逻辑：配置、DSL、事件规划、安全门、循环、日志
    Sources/GammaSkydivePlatform/    # ScreenCaptureKit / Accessibility / CGEvent / 事件 tap
    Sources/GammaSkydiveTransport/   # HTTP + SSE
    Sources/GammaSkydiveCLI/         # gamma-skydive 命令行
    Sources/GammaSkydiveShell/       # 悬浮输入/进度/确认面板 gamma-skydive-shell
    Sources/SelfCheck/               # 自检二进制 self-check
  bench/                     # 客户端基准：stepbench（单步）+ arenabench（完整任务）
    run.sh                   # 跑两类套件并输出统一结论
    stepbench/               # manifest.json + fixtures/
    arenabench/              # manifest.json + verify.py + serve.py + fixtures/ + vendor/（21 case，含 2 个视觉任务）
    tools/make_fixtures.swift
  server/        # 尚未创建
```

新增顶层目录时同步更新本节。

## 文档同步约束（强制）

**每一次确定性的架构代码变化，必须在同一提交内同步修改对应文档。修改文档前必须先完整阅读现有文档，再在其基础上更新。**

### 1. 什么算"架构性变更"

只要改动影响下列任一项，就属于架构性变更，必须改文档：

- 模块边界、模块职责、模块新增或删除
- 公开接口、函数签名、参数语义
- 数据结构字段、字段类型、必填性
- API 路径、请求/响应字段、SSE 事件类型、错误码
- 动作 DSL 的动词、参数、文法、坐标约定
- 安全门规则、确认条件、暂停条件
- 配置键、默认值、取值约束
- 日志字段、持久化格式、保留策略
- 部署拓扑、组件职责、有状态/无状态划分
- 提示词装配结构、token 预算裁剪顺序
- 模型采样参数、版本管理方式

纯重构（不改行为、不改契约、不改数据形状）、注释、格式化、测试补充不属于架构性变更，不需要改文档。

### 2. 操作顺序

1. 定位：按 §3 映射表找到拥有该变更的文档与章节。
2. **先读**：用 Read 完整读取该文档（不得凭记忆改写，不得只读片段）。
3. 后改代码：按文档约定的接口与字段实现，或先改文档再改代码，两者必须在同一提交内一致。
4. 更新文档：在原结构上就地修改，保留既有术语与编号；新增章节插入到对应位置，不重排无关内容。
5. 记账：在该文档末尾「变更记录」追加一行：日期、变更、原因。
6. 交叉检查：若变更同时影响客户端与服务端（如 API 字段），两份文档都要改，并保持引用一致。
7. 自检：提交前确认「代码里出现的每个契约字段/动词/事件/配置键，都能在文档中找到」。

### 3. 变更位置 → 文档映射

| 变更位置 | 必须更新的文档 | 章节 |
|---|---|---|
| 采集、帧结构、变化门控 | `docs/client-skeleton.md` | §4.1、§5、§10 |
| 元素提取、编号、元素表格式 | `docs/client-skeleton.md` | §4.2、§7.4 |
| 观测结构、图像编码参数 | `docs/client-skeleton.md` | §4.3、§10 |
| 脱敏策略 | `docs/client-skeleton.md` | §9 |
| 动作 DSL、坐标换算 | `docs/client-skeleton.md`（权威） | §7 |
| 安全门、确认、暂停、输入锁 | `docs/client-skeleton.md` | §8 |
| 执行器、稳定期、重试 | `docs/client-skeleton.md` | §5、§6、§11 |
| 会话状态、日志、回放 | `docs/client-skeleton.md` | §4.6、§4.7、§12 |
| 客户端配置键 | `docs/client-skeleton.md` | §10 |
| 客户端包结构、命令行入口、自检 | `docs/client-skeleton.md` | §3 |
| 离线/完整任务基准 manifest、期望、评分、报表与结论 | `docs/bench.md` | §3、§4、§5 |
| arenabench 用例分类、来源映射、OSWorld 域覆盖矩阵 | `docs/arenabench-cases.md` | §2、§3、§7 |
| API 路径、请求/响应字段、SSE 事件、错误码 | `docs/server-skeleton.md`（权威） | §4 |
| 模型服务、引擎参数、采样、prefix cache | `docs/server-skeleton.md` | §5 |
| 提示词结构、token 预算 | `docs/server-skeleton.md` | §6 |
| 规划/验证调用时机 | `docs/server-skeleton.md` | §7 |
| 服务端降级、限流、隐私 | `docs/server-skeleton.md` | §8、§9 |
| 指标、告警、部署、容量 | `docs/server-skeleton.md` | §10、§11、§13 |
| 仓库结构、文档规则本身 | `AGENTS.md` | 本文件 |

### 4. 冲突处理

- 行为以代码为准，但文档必须在发现冲突的当次提交内修正，不得留到"以后"。
- 两份文档冲突时，API 相关以 `docs/server-skeleton.md` 为准，本地行为以 `docs/client-skeleton.md` 为准。
- 不允许用"代码即文档"作为不改文档的理由。

### 5. 禁止事项

- 只改代码不改文档，或只改文档不改代码。
- 凭记忆重写文档、删除既有章节、改写术语。
- 在文档中保留与实现不符的示例、字段或默认值。
- 新增文档而不更新 §3 映射表与 §目录。

## 基准回归流程（强制执行）

当用户要求「完成一次 arenabench」或「完成一次 stepbench」时，按以下流程执行一轮，不得跳步：

1. **基线**：先确认工作区状态，不覆盖已有未提交改动；对可能修改的文件做快照（如 `/tmp/<round>_baseline`）。
   - stepbench：`./bench/run.sh --step-only`（或 `./bench/run.sh --step-only --runs N`）。
   - arenabench：`./bench/run.sh --arena-only --mode drive --yes`。
   - 记录通过数、`falseDone`、每个 case 的 outcome/步数/耗时/`verify` 结果。
2. **分析**：结合日志、`~/.gamma-skydive/sessions/<session>/steps.jsonl` 与 `frames/*.elements.txt` 定位失败发生在 setup/verify、客户端/提示词、模型规划还是环境适配；先给出优化方案再改代码。
3. **优化**：优先修环境适配、客户端提示词/循环/manifest 配置；不放宽 `verify`、不改任务语义、不把模型能力问题伪装成测试问题。补必要自检并按「文档同步约束」同步文档。
4. **自检**：`cd client && swift run self-check` 必须通过。
5. **回测**：用与基线相同的命令和参数重跑同一套件，对比通过数、`falseDone`、步数、耗时。
   - 通过数提升，或通过数相同但 `falseDone` 下降，视为有提升，保留优化并在 `docs/bench.md` §9/§10 记录。
   - 没有提升：回滚本次全部优化改动，重新跑一次套件确认回到基线，并记录回滚结论。
6. **收尾**：清理临时目录（如 `~/Desktop/skydive-bench`）、`__pycache__` 和测试留下的应用进程，最终回复说明基线、改动、回测对比、保留或回滚结论及未验证项。

## 文档写作约定

- 正文中文，标识符、字段名、命令用英文。
- 每份文档头部包含：状态、最后更新日期、范围、权威性。
- 契约用表格或代码块表达，不用散文描述字段。
- 未决问题集中在各文档「未决问题」章节，不散落在正文。
- 示例必须可执行或可直接对照实现，禁止伪字段。
- 变更记录只追加，不修改历史行。
