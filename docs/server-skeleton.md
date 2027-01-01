# 服务端骨架（Server Skeleton）

- 状态：骨架 / v0.5（服务端已降级为原始模型推理网关，提示词与校验迁客户端）
- 最后更新：2027-01-01
- 范围：无状态模型网关的 API 契约、DGX Spark 上的模型服务、MacBook 直连网络、容量与可观测性
- 权威性：本文档 §4 是**跨端 API 契约的权威来源**。客户端内部约定见 `docs/client-skeleton.md`；契约变更须两个文档同一提交内同步。

## 1. 定位

服务端是**无状态的原始模型调用网关**：接收客户端已装配好的 `messages` 与可选的 `guided_grammar`，转发给本地 vLLM，并把结果（流式 SSE 或非流式 JSON）原样返回。它不装配提示词、不解析动作、不校验模型输出、不保存会话、不保存帧、不重试模型生成。

### 1.1 职责

- Bearer 鉴权与令牌桶限流
- 校验请求体（大小、字段白名单、消息结构、图像数量与尺寸）
- 把请求字段映射到上游 vLLM（含 `guided_grammar` → `structured_outputs.grammar`）
- 流式（SSE）与非流式转发；客户端断开时 abort 上游
- 上报指标（不含画面内容）
- 模型版本管理与升级

### 1.2 非目标

- 提示词装配、动作 DSL 文法维护与输出校验（由客户端负责）
- 动作解析、按 `caps` 过滤、动作数截断、规划、`done` 前后帧校验（由客户端负责）
- 会话状态、历史、笔记、断点续跑、同会话串行化（由客户端负责）
- 模型输出不合法时的重试（由客户端决定）
- 坐标换算、屏幕几何、多屏逻辑
- 安全门与用户确认（客户端强制）
- 屏幕帧持久化
- 语音、实时视频

### 1.3 前提假设

- 部署平台：单台 NVIDIA DGX Spark（GB10，128 GB 统一内存，273 GB/s，DGX OS / aarch64）
- 模型：Qwen4-35B-A3B（NVFP4 量化，35B 总参 / 3B 激活，带视觉）
- 推理引擎：vLLM DGX Spark 定制镜像，固定镜像 digest 与启动参数（见 §5）
- 网络：MacBook 与 Spark **网线直连**，Spark 固定 `10.10.10.1/24`，MacBook 固定 `10.10.10.2/24`，不依赖 DHCP、路由器、DNS
- 客户端通过 `http://10.10.10.1:8080` 访问网关；vLLM 只监听 `127.0.0.1:8000`
- 一个客户端同时只跑一个会话，同一会话同一时刻只有一个在飞请求（客户端串行化）
- 直连链路视为可信物理链路，使用 Bearer token 鉴权，不启用 TLS；跨网部署时必须启用 TLS

## 2. 组件拓扑

```
MacBook 10.10.10.2 ── 网线直连 ── DGX Spark 10.10.10.1
                                        │
                                  gateway :8080
                              （鉴权/限流/校验/转发）
                                        │
                                        ├──► metrics / trace
                                        └──► vLLM 127.0.0.1:8000
                                                │
                                           DGX Spark GPU
```

| 组件 | 职责 | 有状态 |
|---|---|---|
| gateway | 认证、限流、请求体与图片校验、字段白名单、`guided_grammar` 映射、SSE/JSON 透传、取消上游、绑定 `10.10.10.1` | 否 |
| vLLM worker | 推理、prefix cache、投机解码、xgrammar 结构化输出、批处理 | 仅 KV cache |
| metrics | 计数、耗时、错误率 | 是（聚合指标） |

职责边界（客户端 ↔ 服务端）：客户端负责提示词、动作 DSL 文法、SSE 解析、动作解析/校验/执行、安全门、会话/历史/笔记、`done` 前后帧校验、重试与无进展终止；服务端负责鉴权、限流、体积/图片/字段校验、`guided_grammar` 字段映射、透传与取消上游，不保存提示词、会话或图像，也不解析模型输出。一次任务的时序见 `docs/client-skeleton.md` §2.2。

## 3. 目录

建议目录：

```
server/
  gateway/
    auth.*
    ratelimit.*
    chat.*           # /v1/chat/completions 校验与转发
    grammar.*        # guided_grammar → structured_outputs.grammar 映射
  engine/
    client.*         # vLLM 客户端
    pool.*           # 连接池、超时、取消
  deploy/
    spark/
      docker-compose.yml
      netplan/10-direct.yaml
      systemd/cua-vllm.service
      systemd/cua-gateway.service
      scripts/healthcheck.sh
      scripts/smoke.sh
      .env.example
  tests/
    contract/
    fixtures/
```

动作 DSL 文法与提示词已迁客户端，唯一事实源为 `client/Sources/GammaSkydiveCore/ActionsGrammar.swift` 与 `Prompt.swift`（见 `docs/client-skeleton.md` §6、§7）。部署产物与 `deploy/spark/` 的对应关系见 §13.5。

## 4. API 契约（权威）

### 4.1 通用

- 唯一推理接口：`POST /v1/chat/completions`；旧接口 `/v1/step`、`/v1/plan`、`/v1/verify` 已移除，统一返回 404 `not_found`
- 传输：直连链路用 HTTP；跨网或办公网部署必须 HTTPS
- 认证：请求带 `Authorization: Bearer <token>`；直连联调实例可 `CUA_AUTH=0` 关闭；正式版必填
- 请求头：`Content-Type: application/json`（必填）；`stream=true` 时建议 `Accept: text/event-stream`
- 响应头：`X-Model-Version: <model>@<quant>@<commit>`（如 `qwen4-35b-a3b@nvfp4@local`）、`Content-Type`
- 时间：毫秒整数，UTC
- 版本：路径带 `v1`；破坏性变更升 `v2`，不原地改字段语义
- 服务地址：`http://10.10.10.1:8080`（客户端 base URL）；模型名 `qwen4-35b-a3b@nvfp4@local`
- 服务端无状态：不保存会话、messages、提示词或图片；同一会话串行化由客户端负责

### 4.2 `POST /v1/chat/completions`

请求字段（白名单；出现其他字段返回 400 `invalid_request`）：

| 字段 | 类型 | 必填 | 说明 |
|---|---|---|---|
| `messages` | array | 是 | OpenAI 消息数组，原样转发；服务端不补 system、不裁剪历史 |
| `model` | string | 否 | 仅标注用；网关忽略，上游固定服务端模型。客户端 `transport.endpoint=local` 不发送该字段，`cloud` 端点发送 `transport.cloud.model`（见 `docs/client-skeleton.md` §5.1、§10） |
| `temperature` | float | 否 | 0–2，动作生成建议 0.1，校验建议 0 |
| `top_p` | float | 否 | 0–1，动作生成建议 0.9 |
| `max_tokens` | int | 否 | 1–8192；动作生成默认 512，校验默认 64；客户端 `prompt.thinking=true` 时建议调大 |
| `stream` | bool | 否 | `true` 时按 SSE 转发 |
| `stop` | string \| array | 否 | 原样转发；不要依赖它切分动作行 |
| `chat_template_kwargs` | object | 否 | 透传给模型 chat template：默认关闭思考 `{"enable_thinking": false}`；客户端 `prompt.thinking=true` 时动作生成请求传 `true`，`done` 校验请求恒为 `false` |
| `guided_grammar` | string | 否 | EBNF 文法；网关改写为上游 `structured_outputs.grammar` |
| `stream_options` | object | 否 | 如 `{"include_usage": true}` |

禁止字段（不在白名单，直接 400）：`n`、`response_format`、`guided_decoding`、`logprobs`、`structured_outputs`。

`messages` 结构：

- 标准 OpenAI 形态，`content` 可为字符串或 `[{type:"text"|"image_url", ...}]` 数组
- `system` 必须由客户端提供；服务端不注入、不替换
- 图片必须是 `data:image/...;base64,...` data URL，不接受 http URL
- 单次请求最多 2 张图（动作生成 1 张，`done` 校验前后帧 2 张，坐标精修局部放大图每次 1 张）；单图解码后长边 ≤ 1600 px
- 任务、`[elements]`、`[history]`、`[notes]` 等全部由客户端写入消息文本（推荐结构见 `docs/client-skeleton.md` §4.3、§6）

非流式响应（上游 JSON 原样返回）：

```json
{
  "id": "chatcmpl-...",
  "object": "chat.completion",
  "model": "qwen4-35b-a3b",
  "choices": [{
    "index": 0,
    "message": {"role": "assistant", "content": "click #12"},
    "finish_reason": "stop"
  }],
  "usage": {"prompt_tokens": 1024, "completion_tokens": 4, "total_tokens": 1028}
}
```

- `choices[0].message.content` 为模型输出，可能含多行；`choices[0].finish_reason` 为 `stop` / `length`
- `finish_reason=length` 表示被 `max_tokens` 截断，客户端丢弃未换行尾行或重试
- `usage` 为 token 统计

流式响应（`stream=true`，`text/event-stream`，每个上游 chunk 到达即写出）：

```
data: {"choices":[{"index":0,"delta":{"role":"assistant","content":"click"},"finish_reason":null}]}

data: {"choices":[{"index":0,"delta":{"content":" #12"},"finish_reason":null}]}

data: {"choices":[{"index":0,"delta":{},"finish_reason":"stop"}]}

data: {"choices":[],"usage":{"prompt_tokens":1024,"completion_tokens":4,"total_tokens":1028}}

data: [DONE]
```

- `usage` chunk 的 `choices` 为空数组；`delta.content` 可能为空，忽略即可
- 流开始后上游出错，先发一个错误事件再发 `[DONE]`，然后关闭流：

```
data: {"error":{"message":"upstream request timed out","type":"timeout_error","code":"upstream_timeout"}}

data: [DONE]
```

取消：客户端关闭连接后，网关取消上游生成并释放并发槽（实测首 chunk 后断开，vLLM `num_requests_running` 0.5 s 内归零）。

约束：

- `messages` 原样转发；不注入 system prompt、不裁剪历史、不解析动作、不按 `caps` 过滤、不截断动作数
- `guided_grammar` 由网关映射到上游 `structured_outputs.grammar`；不传则无文法约束；服务端不保存、不替换、不校验文法内容；文法非法时上游 400 经网关透传为 `invalid_request`
- 网关并发槽 4 个，与 vLLM `max-num-seqs=4` 对齐；等待超过 4 s 返回 429 `queue_full`

### 4.3 `GET /healthz` `GET /readyz` `GET /metrics`

- `/healthz`：进程存活，200
- `/readyz`：模型已加载、已完成一次带图预热请求、上游 vLLM 可服务，返回 200；否则 503（此时不要发推理请求）
- `/readyz` 返回示例：`{"status":"ready","model":"qwen4-35b-a3b@nvfp4@local","vllm":true,"warmup":true}`
- `/metrics`：Prometheus 文本格式，见 §10

### 4.4 限制

| 项 | 值 | 超限 |
|---|---|---|
| 请求体 | 4 MB | 413 `payload_too_large` |
| 上下文总长度 | ≤ 8192 token（prompt + 生成） | 上游 400，网关透传 |
| 图片数量 | ≤ 2 张 | 400 `too_many_images` |
| 图片格式 | base64 data URL | 400 `invalid_image` |
| 图片长边 | ≤ 1600 px | 413 `image_too_large` |
| `max_tokens` | 1–8192 | 400 `invalid_request` |
| 未知字段 | 白名单外拒绝 | 400 `invalid_request` |

服务端关键配置：`max-model-len=8192`、prefix caching 开启、xgrammar 结构化输出、单请求上游超时 120 s、网关并发槽 4。

### 4.5 错误码与重试

错误体统一 OpenAI 风格：

```json
{"error": {"message": "...", "type": "invalid_request_error", "code": "invalid_request"}}
```

| HTTP | `code` | 含义 | 客户端可重试 |
|---|---|---|---|
| 400 | `invalid_request` / `invalid_messages` / `invalid_image` / `too_many_images` | 字段、消息或图片非法 | 否，先修请求 |
| 401 | `unauthorized` | token 缺失或错误 | 否 |
| 404 | `not_found` | 旧接口 `/v1/step` `/v1/plan` `/v1/verify` 已移除 | 否 |
| 413 | `payload_too_large` / `image_too_large` | 请求体或图片超限 | 否，先缩图/减字段 |
| 429 | `queue_full` / `rate_limited` | 并发队列满 / 超过 QPS | 是，指数退避 |
| 503 | `model_not_ready` / `upstream_unavailable` | 模型未就绪 / vLLM 不可用 | 是，等 `/readyz` 或退避 |
| 504 | `upstream_timeout` | 上游超过 120 s | 是，降低 `max_tokens` 后重试一次 |

重试建议：

- 400/401/413/404：不重试，先修请求
- 429/503：指数退避，初始 0.5 s，最多 3 次
- 504：降低 `max_tokens`（如 128 → 64）或减少图片后重试一次
- 流式请求中途断开：客户端可以重发，但同一会话要避免两个请求并行

## 5. 模型服务（DGX Spark + vLLM 定制镜像）

### 5.1 运行环境

| 项 | 值 |
|---|---|
| 硬件 | DGX Spark，GB10，128 GB 统一内存，273 GB/s，140 W TDP |
| 系统 | DGX OS（Ubuntu 24.04 aarch64） |
| 驱动 | 默认 580.x；590.x 有 GB10 统一内存 CUDAGraph 死锁报告，升级前必须先验证 |
| CUDA | 13.x，目标架构 `sm_121a` |
| 镜像 | `eugr/spark-vllm`（DGX Spark 定制镜像），固定 digest，只用 arm64 |
| 模型 | `local-inference-lab/Qwen4-35B-A3B-NVFP4`（或等价 NVFP4 权重） |
| 权重体积 | 约 21 GB（NVFP4），存放于本地 NVMe |

镜像与权重都必须固定到 tag/digest，不允许 `latest` 漂移。升级流程见 §5.6。

### 5.2 启动参数

以 `eugr/spark-vllm-docker` 的 `recipes/qwen4-35b-nvfp4.yaml` 为基线，按本负载调整：

| 参数 | 值 | 说明 |
|---|---|---|
| `--max-model-len` | 8192 | 本负载单请求 2–4k，留余量 |
| `--max-num-seqs` | 4 | 单用户，保护 p95 |
| `--max-num-batched-tokens` | 4096 | 与上一条配套 |
| `--gpu-memory-utilization` | 0.80 | 统一内存，必须给 OS 留余量 |
| `--kv-cache-dtype` | fp8 | 省内存，精度足够 |
| `--enable-prefix-caching` | 开 | 命中 system + task 前缀 |
| `--tokenizer-mode` | qwen4 | 与模型匹配 |
| `--reasoning-parser` | qwen4 | 预留；客户端默认通过 `enable_thinking=false` 关闭思考（`prompt.thinking` 可配） |
| `--tool-call-parser` | qwen4 | 预留 |
| `--compilation-config` | `{"cudagraph_mode":"FULL_AND_PIECEWISE"}` | 降低调度开销 |
| `--speculative-config` | `{"method":"mtp","num_speculative_tokens":3}` | 投机解码，Spark 上的主要提速手段 |
| `--guided-decoding-backend` | xgrammar | 动作 DSL 约束 |
| `--disable-log-requests` | 开 | 不落请求内容 |
| `--host` | 127.0.0.1 | 只允许网关访问 |
| `--port` | 8000 | 内部端口 |

如果镜像提供 `--gpu-memory-utilization-gb` 补丁，优先用绝对值（约 108–112 GiB），避免统一内存动态变化导致 OOM。所有 flag 以镜像内 `vllm serve --help` 为准。

### 5.3 采样与思考模式

| 用途 | temperature | top_p | max_tokens | 思考 |
|---|---|---|---|---|
| 动作生成 | 0.1 | 0.9 | 512 | 默认关（`prompt.thinking` 可配，默认 `false`） |
| `done` 校验 | 0 | 1.0 | 64 | 关 |
| 坐标精修（客户端可选；单点动作或 `drag` 首/末点各一次请求） | 0 | — | 32 | 关 |

参数由客户端在请求里显式传入，网关只透传；动作生成请求默认带 `chat_template_kwargs: {"enable_thinking": false}`，客户端 `prompt.thinking=true` 时带 `enable_thinking=true`，`done` 校验请求恒带 `enable_thinking=false`（以模型 chat template 字段名为准）。部署后用一次带图请求确认默认配置下返回中没有思考段；思考 token 在 273 GB/s 的机器上会直接吃掉 TTFT，且可能把 `max_tokens` 耗尽导致 `content=null`。

### 5.4 前缀缓存布局

前缀缓存由客户端构造的 `messages` 决定，网关透明转发；客户端保持如下顺序：

`system`（固定规则 + DSL 说明 + caps）→ `user` 文本（task → `[elements]` → `[history]` → `[notes]`）→ `image`。

- `system` 跨请求不变，`task` 在会话内稳定，命中率最高
- `elements`、`history`、`notes`、`image` 每步变化，放在最后
- 单机单 worker，不需要会话路由；未来多 worker 时不依赖会话粘性（无状态）
- 前缀中禁止出现时间戳、请求 ID、随机种子、动态 `caps`

### 5.5 Grammar

- 客户端持有 EBNF 文法，随每个请求的 `guided_grammar` 字段发送；服务端不保存、不替换、不校验文法内容
- 网关把 `guided_grammar` 改写为上游 vLLM 的 `structured_outputs: {"grammar": "..."}`（当前 vLLM 版本已移除 `guided_grammar` 字段），使用 xgrammar 后端
- 文法写错时上游返回 400，网关透传为 `invalid_request`
- 当前客户端文法覆盖 17 个动词（click/double/right/move/drag/scroll/type/select/append/focus/press/open/wait/point/say/done/fail），定义见 `client/Sources/GammaSkydiveCore/ActionsGrammar.swift` 与 `docs/client-skeleton.md` §7
- `caps` 过滤、元素编号校验、坐标范围校验均由客户端在生成后执行，服务端不参与

### 5.6 模型版本与升级

- 响应头返回 `X-Model-Version: <model>@<quant>@<commit>`
- 动作生成与 `done` 校验复用同一网关与模型，天然同版本
- 升级流程：拉新镜像 → 在临时端口起一个新 worker → 用黄金集跑 20 个任务 → 切换 → 保留旧镜像回滚
- 升级不改变 API 字段；字段变更按 §4.1 走版本升级

### 5.7 已知问题与处理

| 问题 | 处理 |
|---|---|
| 驱动 590.x 的 CUDAGraph 死锁报告 | 固定 580.x，确认前不升级 |
| 统一内存被页缓存挤占导致 OOM | `gpu-memory-utilization` ≤ 0.8，或用绝对值补丁 |
| Arm64 镜像缺失 | `docker manifest inspect` 先验，只用带 arm64 的 tag |
| 首次请求慢 | 启动后先发一次「1024 图 + 2k 文本」预热请求，再置 `/readyz` |
| 视觉编码吃带宽 | 客户端降到长边 1024；细节用 `inspect` 裁剪 |
| 客户端断连后生成未停 | 网关向 vLLM 发 abort，确认 `num_requests_running` 回落 |
| 上游不认 `guided_grammar` | 网关改写为 `structured_outputs.grammar` 再发上游 |
| 客户端漏传 `enable_thinking=false` | 默认配置下模型输出思考段会吃光 `max_tokens`；客户端默认显式关闭，仅 `prompt.thinking=true` 时动作生成开启 |
| 并发超过 4 | 网关排队，等待超过 4 s 返回 429 `queue_full` |

## 6. 提示词装配（已迁客户端）

服务端不再装配提示词。客户端在 `PromptBuilder`（`client/Sources/GammaSkydiveCore/Prompt.swift`）中构造 `messages`，经 `POST /v1/chat/completions` 发送：

- `system`：固定规则、动作 DSL 语义、`caps`；固定规则含通用目标优化规则（任务文本提及评分、等级、排名、可选收集物/加分项或要求高分时，在完成全部必选要求的前提下主动争取可选加分与额外目标、优化结果质量，不只满足最低通过条件；尝试可选目标有失败风险时不影响必选目标，措辞通用、不含具体 case 名词）；固定规则另含通用终端、文件产出、长面板与重复失败自纠错约束（终端一次一条单行命令并先确认真实路径、命令失败先读输出再换方法；`say` 仅是会话笔记，须实际产出并验证文件后才能 `done`；长列表字体/选项面板用键盘或搜索定位、或在终端一次完成；每步输出动作、连续两步无变化时换一种方式、不原样重发，措辞通用且不含具体 case 或文件名）
- `user`：`content` 数组 = 文本（任务 + `[elements]` + `[history]` + `[notes]`）+ 1 张 `image_url` 截图（data URL；客户端可在上传前按 `prompt.coordinate_grid=true` 与 `prompt.coordinate_grid_interval` 叠加坐标网格，宽高与坐标系不变，服务端原样转发）；`[notes]` 可含客户端 arenabench 事件日志生成的观察注记（如 `观察：游戏事件：…`），服务端按普通文本原样转发
- `[elements]` 由客户端生成：除当前窗口/焦点窗口控件外，客户端还会在末尾追加应用菜单栏顶层项（`menubaritem`）与已展开菜单项（`menuitem`）；服务端按普通文本原样转发，白名单字段与请求结构不变
- 请求参数：`temperature=0.1`、`top_p=0.9`、`max_tokens=512`、`stream=true`、`stream_options.include_usage=true`、`chat_template_kwargs.enable_thinking=<prompt.thinking>`（默认 `false`；`done` 校验恒为 `false`）、`guided_grammar=ActionsGrammar.ebnf`

字段定义、截断规则与请求示例见 `docs/client-skeleton.md` §4.3、§6。

客户端本地另有可选配置 `loop.drift_compensation`（bool，默认 `false`）与 `loop.drift_compensation_max_px`（默认 400）：仅在坐标动作交给客户端执行器前，用最新本地帧与模型帧做灰度平移匹配并修正客户端执行坐标；不改变上行 `messages`、图像、请求字段或服务端 API 契约，服务端无感知（详见 `docs/client-skeleton.md` §6、§10）。

客户端本地另有可选配置 `loop.coordinate_refinement`（bool，默认 `false`）与 `loop.coordinate_refinement_radius`（int，默认 240，校验 100–600）：开启后对像素坐标动作（`click` / `double` / `right` / `move` 的 `x y` 形式，以及 `drag` 的起点与终点）在动作执行前额外发非流式坐标精修请求——单点动作 1 次，`drag` 起点与终点各 1 次并行（一次动作最多 2 次请求；多点 `drag` 的中间点不精修）；每次请求 `messages` 为一条 `system`（通用坐标核对规则，独立在 `CoordinateRefiner.swift`，不修改 `PromptBuilder.stepRules`）+ 一条 `user`（文本 + 1 张局部裁剪放大 JPEG），`temperature=0`、`max_tokens=32`、`chat_template_kwargs.enable_thinking=false`、`guided_grammar` 只允许 `keep` 或两个整数；服务端按普通 chat 请求原样透传，不改变跨端 API 字段、白名单与请求结构；默认关闭时不发该请求，行为与旧版一致（详见 `docs/client-skeleton.md` §4.3、§6、§10）。

### 6.1 token 预算（单步，客户端参考）

| 部分 | 估算 |
|---|---|
| system（规则 + DSL + caps） | 700–1000 |
| task | 50–150 |
| elements | 400–1800（≤ 120 行） |
| history | 120–260（含元素语义与失败前缀，≤ 8 条） |
| notes | ≤ 800 |
| image（1024 长边） | 900–1500 |
| 输出 | ≤ 512（默认；`prompt.max_tokens` 可配至 8192） |
| **合计** | **约 2–5k** |

客户端裁剪顺序：`elements` 截断到 `prompt.max_elements`（默认 120，配置上限 120）→ `history` 截断到 `prompt.history_limit`（默认 8）→ 图像长边 1024（服务端硬上限 1600）。禁止裁剪 `system`、`task`。

### 6.2 提示词与文法变更

`Prompt.swift`、`ActionsGrammar.swift` 与 `prompt.*` 配置的改动视为架构性变更：须同步更新 `docs/client-skeleton.md` 并跑 `docs/bench.md` 的 stepbench/arenabench 评测。

## 7. 规划与验证调用（已迁客户端）

服务端不再提供 `/v1/plan` 与 `/v1/verify`。

| 调用 | 由谁发起 | 触发 | 输入 | 成本 |
|---|---|---|---|---|
| `done` 校验 | 客户端 | 解析到 `done` 后先跑 `DoneGuard` 文本守卫（命中未过关/失败/超时/结算语境词或 a<b 的正确率/准确率指标等否定结论则直接驳回，不发校验请求；仅得分 a/b 不判负）；未命中且 `loop.verify_before_done=true` 或指标/结算型 `done` 缺少成功标记时发前后帧校验（actions 取会话动作尾部 24 条，为空记 `(无)`） | 非流式 chat 请求：text + before 图 + after 图 | 中 |
| 坐标精修 | 客户端（可选） | `loop.coordinate_refinement=true` 且动作为单点像素坐标 `click` / `double` / `right` / `move` 或 `drag` 的起点/终点，在动作交给执行器前（先于漂移补偿）；`drag` 两端并行各 1 次请求 | 非流式 chat 请求：通用 system 文本 + user 文本 + 1 张局部裁剪放大图；`temperature=0`、`max_tokens=32`、`enable_thinking=false`、`guided_grammar` 只允许 `keep` 或两个整数 | 低 |
| 规划 | 客户端（可选，未实现调用点） | — | 纯文本 chat 请求，无图 | 低 |

`done` 校验请求约定：

- `messages`：单条 `user`，`content` 数组依次为 `text`、before 图、after 图
- `temperature=0`、`max_tokens=prompt.verify_max_tokens`（默认 64）、`chat_template_kwargs.enable_thinking=false`、可选 `guided_grammar`（`root ::= verdict " " string`，`verdict ::= "ok" | "reject" | "unknown"`）
- 客户端解析首词：`ok` 通过；`reject` 驳回（记 `FAILED: verify_failed`、notes 前置“验证驳回：…”并继续）；`unknown`/空回复/解析失败/请求失败按无结论 fail-open（指标/结算型 `done` 缺少成功标记时例外：仅 `ok` 通过，其余按 `verify_failed` 驳回）
- 客户端在发校验请求前先用 `DoneGuard.negativeConclusion(in:)` 检查 `done` 文本：明确表达任务未达成（中文未过关/未通过/未完成/失败/超时/未达标/0 分等，英文 not passed/failed/timeout/not completed 等，大小写不敏感；排除 `已通过验证`/`没有失败记录`/`没有超时` 等正向上下文）或命中仅在缺少成功标记时判负的结算语境词（中文 `游戏结束`/`游戏已结束`/`游戏已经结束`/`本局结束`/`本局已结束`/`本局已经结束`/`本回合结束`/`本回合已结束`/`本回合已经结束`/`本轮结束`/`本轮已结束`/`本轮已经结束`/`结算`，英文 `game over`/`game ended`）与未达标正确率指标（`正确率`/`准确率` a/b 且 a<b，英文 `accuracy` a/b 且 a<b；`得分 a/b` 与英文 `score`/`scored a/b` 因分母是满分或加分上限而非通关门槛，不单独判负，`已到达终点，得分 702/1000` 放行；成功标记为中文 `通关成功`/`挑战成功`/`过关成功`/`成功过关`/`已过关`/`恭喜过关`/`已通关`/`结算成功`/`任务完成`/`任务已完成`/`成功完成`、英文 `level passed`/`level cleared`/`you win`/`victory`/`success`）时直接按驳回处理（历史记 `FAILED: rejected_done`，`notes` 前置 `结论自相矛盾：…`，与 verify reject 共用 `blockedDones` 计数，达 `no_progress_limit` 以 `failed` 结束、原因 `done rejected N times`），不发校验请求；`done.text` 为空时跳过守卫。`DoneGuard.requiresSuccessEvidence(in:)` 在未命中否定结论后检查正确率/结算语境型 `done` 是否缺少成功标记（仅含 `得分 a/b` 的 `done` 不触发，按普通 `done` 流程处理）：为 true 时即使 `loop.verify_before_done=false` 也发一次校验请求（`emit("done guard: metric done requires explicit verify")`），且仅 `ok` 通过，`reject`/`unknown`/无结论/请求异常一律按 `FAILED: verify_failed` 与 `notes` 前置 `验证驳回：结果指标缺少明确成功证据…` 驳回并计入 `blockedDones`（连续 `no_progress_limit` 次以 `failed` 结束、原因 `verification rejected done N times`）；普通文本 `已结束`、`完成 1/2 项`、`已完成 5/5 项` 不误伤。校验提示词要求：任务要求达成某个目标、通过某项测试或通关某个游戏关卡而截图显示未过关、失败、结算未达标、超时或任务要求的结果明显没有出现时必须输出 `reject` 并说明未达成项，不得因为动作记录结束或模型自称完成就输出 `ok`，结算画面显示未过关/失败/未达标/超时时即使动作记录看起来完整也输出 `reject`；即使任务文本只要求看到结算或结果画面就停下，只要结算或结果画面显示未过关、失败、未达标，或任务要求达成的结果指标（如正确率）明显未达任务要求，也必须输出 `reject` 并说明未达成项；仅展示得分 a/b（b 为满分或加分上限、任务未要求达到该分值）不能单独判为未完成，画面有任务要求的达成证据时可输出 `ok`；输出 `ok` 必须引用截图或动作记录中的明确完成证据，证据不足时输出 `unknown`

坐标精修请求约定：

- 仅在客户端 `loop.coordinate_refinement=true` 且动作为带 `x y` 目标的 `click` / `double` / `right` / `move`，或 `drag`（含多点 `drag`）的起点与终点时触发；`drag` 起点与终点各发 1 次请求且并行发出（一次动作最多 2 次，单次响应结构不变），中间点 `via` 不精修；元素 `#N` 寻址、`scroll` / `point` 与语义动作不触发；默认关闭时不发
- 客户端从模型帧以目标点/端点为中心裁剪 `2 × loop.coordinate_refinement_radius` 像素窗口（窗口不超过帧并 clamp 到帧内），按最多 3 倍放大且长边 ≤ 1600 px 后以 JPEG（q0.8）随 `user` 消息发送；`messages` 为一条 `system` + 一条 `user`（文本 + 1 张图）
- 客户端解析 `keep` 或修正后的原图坐标 `x y` 并 clamp 到帧范围；空响应、非法格式、请求失败或超过客户端 4 s 超时一律静默回退对应点的原坐标（`drag` 两端独立回退），不阻塞主流程，也不改变服务端契约

详见 `docs/client-skeleton.md` §6。生成与校验复用同一 worker，会争抢 KV 与带宽，校验频率由客户端控制（每次 `done` 一次）。

## 8. 安全与隐私

- 服务端把请求与模型输出视为**不可信输入**：只做格式、体积、图片校验与透传，不执行、不解释
- 不持久化图像、音频、messages 与提示词原文；日志只记录哈希、长度、耗时、错误码
- 可选调试模式：客户端显式同意 + 已脱敏帧，保留 ≤ 24 小时，默认关闭
- 请求日志脱敏：消息文本与图片默认不落盘
- 每 token 限流；单租户并发上限可配
- 拒绝服务端侧的任何"代执行"接口（不存在动作执行端点）
- 直连链路使用 Bearer token；token 不写入镜像、不写进日志
- 网关只绑定 `10.10.10.1`，禁止 `0.0.0.0`

## 9. 降级策略

| 情况 | 降级 |
|---|---|
| worker 未就绪 | 503 `model_not_ready` / `upstream_unavailable`，客户端退避并检查 `/readyz` |
| 队列积压 | 429 `queue_full`，返回 `Retry-After`；客户端退避重试 |
| 模型输出空/不合法 | 客户端用 `temperature=0` 重试一次；仍失败计入静默步，连续无进展终止 `no_progress` |
| 图像过大 | 服务端不自动缩图，直接 413 `image_too_large`；客户端缩到 ≤ 1024 后重试 |
| 文法非法 | 上游 400 经网关透传为 `invalid_request`；客户端修文法 |
| 上游超时 | 504 `upstream_timeout`；客户端降 `max_tokens` 重试一次或放弃本步 |
| 客户端取消 | 网关 abort 上游并释放并发槽 |
| 显存不足 | 拒绝新请求，保留现有会话；不自动降 `max-model-len` |

## 10. 可观测性

网关指标（Prometheus）：

| 指标 | 类型 | 标签 |
|---|---|---|
| `cua_gateway_requests_total` | counter | `status`, `model`, `stream` |
| `cua_gateway_latency_ms` | histogram | `model`, `stream` |
| `cua_gateway_ttft_ms` | histogram | `model` |
| `cua_gateway_tokens_total` | counter | `direction`, `model` |
| `cua_gateway_grammar_rewrites_total` | counter | `result`（`mapped` / `error`） |
| `cua_gateway_errors_total` | counter | `status`, `code` |
| `cua_gateway_inflight` | gauge | — |
| `cua_gateway_queue_depth` | gauge | — |
| `cua_gateway_request_bytes` | histogram | — |

引擎侧同时抓取 vLLM `/metrics`：`vllm:num_requests_running`、`vllm:num_requests_waiting`、`vllm:gpu_cache_usage_perc`、`vllm:time_to_first_token_seconds`、`vllm:request_success_total`。

追踪字段：`request_id`、`model_version`、`status`、`latency`、`prompt_tokens`；不含任务文本、messages 与图像。

告警：首 token p95 > 1.5 s、错误率（5xx/429）> 5%、grammar 映射失败 > 0、`num_requests_waiting` 持续 > 0、GPU 缓存使用率 > 90%。

## 11. 容量与成本

单台 Spark，按「一个用户、1–2 个并发会话」规划：

| 项 | 值 |
|---|---|
| 权重（NVFP4） | 约 21 GB |
| KV（FP8，4k 上下文 × 4 会话） | 数 GB |
| 剩余内存 | 约 90 GB，留给 OS、视觉编码、页缓存 |
| 解码（MTP 开） | 70–110 tok/s（以实测为准） |
| 单步耗时 | 0.6–1.0 s（2–3k 上下文 + 一张图） |
| 并发 | `max-num-seqs=4`，超过即排队并受 429 限制 |

瓶颈是 273 GB/s 的内存带宽与视觉编码，不是算力。容量规划以**并发会话数**为单位，不以 QPS 为单位；同一会话天然串行（客户端保证）。

成本控制手段：客户端将图像长边压到 1024、元素表 ≤ 120 行、history ≤ 8、默认关闭思考模式（`prompt.thinking=false`）、prefix cache 命中率监控；`done` 校验按需触发。

## 12. 测试

| 层级 | 内容 |
|---|---|
| 契约 | 固定请求夹具校验白名单字段、未知字段 400、图片数量/长边限制、SSE chunk 顺序与 `[DONE]`、错误码、取消、`guided_grammar` 映射 |
| 透传 | `guided_grammar` 改写为上游 `structured_outputs.grammar`；`messages` 不被修改 |
| 回放 | 用客户端录制的历史观测离线重跑，比较动作差异 |
| 黄金集 | 20–30 个任务的观测序列，改模型或网关后必须全跑 |
| 负载 | 合成会话压测，观察 p95、队列深度、OOM |
| 灰度 | 新旧模型版本并行，对比成功率与步数 |
| Spark 实机 | 按 §13.6 清单验收：冷启动、直连、带图请求、持续负载、拔插网线、重启 |

评测指标（由客户端 bench/arenabench 统计）：任务成功率、平均步数、单步 p95、`done` 驳回率、无进展终止率、TTFT p95。

客户端 `docs/bench.md` 的 manifest 可作为黄金集的冒烟子集：改模型后先跑 bench，再跑全量回放。

## 13. 部署（DGX Spark + MacBook 直连）

### 13.1 物理连接与地址

```
MacBook                          DGX Spark
10.10.10.2/24  ── 网线直连 ──   10.10.10.1/24
                                    gateway :8080
                                    vLLM    127.0.0.1:8000
```

- 一根 Cat6 网线直连，不经过路由器/交换机
- Spark 固定 `10.10.10.1/24`，MacBook 固定 `10.10.10.2/24`，不设网关、不设 DNS
- 客户端 base URL：`http://10.10.10.1:8080`
- 端口分配：`8080` 对外（gateway），`8000` 仅回环（vLLM），`22` 仅管理
- 必须满足：重启后地址自动恢复、拔插网线 10 秒内恢复、不依赖 DHCP

### 13.2 Spark 侧配置

网卡名以 `ip -br link` 为准，下面用 `<if>` 代替。

临时验证：

```bash
sudo ip addr add 10.10.10.1/24 dev <if>
sudo ip link set <if> up
ip -br addr show <if>
```

持久化（DGX OS 使用 NetworkManager）：

```bash
sudo nmcli con add type ethernet ifname <if> con-name cua-direct \
  ipv4.method manual ipv4.addresses 10.10.10.1/24 \
  ipv4.gateway "" ipv4.dns ""
sudo nmcli con up cua-direct
```

或 netplan（二者择一，不要同时配）：

```yaml
network:
  version: 2
  ethernets:
    <if>:
      addresses: [10.10.10.1/24]
      dhcp4: false
      optional: true
```

### 13.3 MacBook 侧配置

GUI：系统设置 → 网络 → 以太网（或 USB-C 适配器）→ 详细信息 → TCP/IP → 手动：
IP `10.10.10.2`，子网掩码 `255.255.255.0`，路由器留空。

命令行：

```bash
networksetup -listallhardwareports
sudo networksetup -setmanual "USB 10/100/1000 LAN" 10.10.10.2 255.255.255.0 ""
```

同时连 Wi-Fi 时不需要改默认路由：`10.10.10.0/24` 走有线，其他流量仍走 Wi-Fi。若开了 VPN，确认它没有接管 `10.10.10.0/24`。

网关尚未实现时，用 SSH 隧道做引擎验收，不要把 8000 直接暴露：

```bash
ssh -N -L 8000:127.0.0.1:8000 <user>@10.10.10.1
curl http://127.0.0.1:8000/v1/models
```

### 13.4 端口与防火墙

- gateway 只绑定 `10.10.10.1:8080`，禁止 `0.0.0.0`
- vLLM 只绑定 `127.0.0.1:8000`，不 publish 到宿主机外
- Docker 的 `-p 8000:8000` 会绕过 ufw；必须写成 `-p 127.0.0.1:8000:8000`，或使用 host 网络 + `--host 127.0.0.1`
- ufw 规则：

```bash
sudo ufw allow from 10.10.10.0/24 to any port 8080 proto tcp
sudo ufw deny 8000/tcp
sudo ufw enable
```

- 若 Spark 同时接入办公网：8080 只允许 `10.10.10.0/24`，其他来源拒绝；跨网访问必须走 HTTPS

### 13.5 服务启动

部署产物放在 `deploy/spark/`：

| 文件 | 用途 |
|---|---|
| `docker-compose.yml` | vLLM 容器，固定镜像 digest，host 网络，监听 `127.0.0.1:8000` |
| `netplan/10-direct.yaml` | 直连地址 |
| `systemd/cua-vllm.service` | 开机启动、失败重启 |
| `systemd/cua-gateway.service` | 网关启动，依赖 vLLM ready |
| `scripts/healthcheck.sh` | 检查 `/healthz`、`/readyz`、模型版本 |
| `scripts/smoke.sh` | 发送一张固定测试图，验证 SSE 与 grammar |
| `.env.example` | 模型路径、镜像 digest、token、端口 |

阶段 A 只需要 `docker-compose.yml`、`netplan/10-direct.yaml`、`systemd/cua-vllm.service` 和 `scripts/healthcheck.sh`；gateway 相关文件随实现补齐。

启动顺序：网卡地址 → Docker → vLLM（加载模型）→ 预热请求 → gateway → `/readyz` 通过。

systemd 单元的关键约束：

```ini
[Unit]
After=network-online.target docker.service
Wants=network-online.target
Requires=docker.service

[Service]
Restart=always
RestartSec=10
ExecStart=/usr/bin/docker compose -f /opt/cua/docker-compose.yml up

[Install]
WantedBy=multi-user.target
```

### 13.6 验收清单

分两阶段，避免网关未就绪时阻塞引擎验收：

- **阶段 A（引擎）**：只跑 vLLM，经 §13.3 的 SSH 隧道访问 `127.0.0.1:8000`；验第 3–8 项。
- **阶段 B（网关）**：`deploy/spark/` 与网关实现就绪后；验第 1、2、3、9、10、11 项。

| # | 阶段 | 检查 | 通过标准 |
|---|---|---|---|
| 1 | B | `ping 10.10.10.1` | 从 MacBook 通，丢包 0 |
| 2 | B | `curl http://10.10.10.1:8080/healthz` | 200 |
| 3 | A/B | `/readyz` / 引擎健康检查 | 200，`warmup=true`，返回模型版本 |
| 4 | A | 带图 `/v1/chat/completions` + `guided_grammar` | 首行动作 TTFT ≤ 1.5 s，响应头有 `X-Model-Version` |
| 5 | A | 解码速度 | ≥ 60 tok/s（MTP 开） |
| 6 | A | grammar / 流式 | 50 次请求输出符合文法；`stream=true` 收到多个 `delta.content` 并以 `[DONE]` 结束 |
| 7 | A | 取消 | 请求中断后 `num_requests_running` 10 秒内归零 |
| 8 | A | 持续负载 | 10 分钟压测无 OOM、无降频告警 |
| 9 | B | 拔插网线 | 10 秒内恢复，客户端重连成功 |
| 10 | B | 重启 Spark | 地址与服务自动恢复，`/readyz` 5 分钟内通过 |
| 11 | B | 端口暴露 | 从办公网无法访问 8000；8080 仅 `10.10.10.0/24` 可访问 |
| 12 | B | 网关限制 | 请求体 > 4 MB 返回 413；图片 1601 px 返回 413 `image_too_large`；`max_tokens=8193` 返回 400；未知字段返回 400；旧接口返回 404 |
| 13 | B | 客户端联调 | `done` 校验返回 `reject` 时任务不结束；默认配置下客户端发 `enable_thinking=false` 后无思考段 |

阶段 A 通过即可认为“模型与推理链路可用”；阶段 B 才代表“服务端可交付”。

### 13.7 故障排查

| 现象 | 检查 |
|---|---|
| MacBook ping 不通 | 网卡是否 up、IP 是否同网段、VPN 是否接管路由、网线/适配器 |
| 8080 拒绝连接 | gateway 是否绑定 `10.10.10.1`、ufw 规则、systemd 状态 |
| 8000 从外部可访问 | 容器 publish 写成了 `0.0.0.0`，改成回环 |
| 首请求超时 | 模型未加载完、预热未做、`/readyz` 误报 |
| OOM | `gpu-memory-utilization` 过高、页缓存挤占 |
| 速度骤降 | 驱动 590、散热降频、并发超过 4、上下文暴涨 |
| 拔插网线不恢复 | NetworkManager 连接未设为自动、`optional` 未配 |

## 14. 未决问题

- 直连是否启用 TLS（当前否，Bearer token 鉴权；跨网必须启用）
- 网关实现语言与是否独立进程
- MacBook 网口型号 / USB-C 适配器兼容性
- NVFP4 量化后的坐标准确率验证
- 多 Spark 扩展（当前单机，不需要）
- 客户端提示词与文法的迭代节奏、是否需要服务端保存版本审计（当前由客户端仓库管理）
- 上游 token 超限（>8192）目前透传 400，是否改为网关预检并返回明确错误码

## 15. 变更记录

| 日期 | 变更 | 原因 |
|---|---|---|
| 2026-12-16 | 创建骨架 | 初版契约与容量约定 |
| 2026-12-16 | v0.2：固定 vLLM DGX Spark 定制镜像与 Qwen4-35B-A3B NVFP4 启动参数；新增 MacBook 网线直连（10.10.10.1/24、客户端 8080、vLLM 8000）；重写 §5 与 §13；补充验收清单与故障排查 | 部署平台确定为 DGX Spark，需交付实机部署测试 |
| 2026-12-16 | `caps` 增加 `focus`；§5.5 明确文法须覆盖 `type #N "text"` 与 `focus #N`；§6.2 说明元素表客户端上限 120、超预算降到 80 | 客户端 v0.2 新增元素形式动作与 `focus` 动词，两份文档动词表须一致 |
| 2026-12-17 | `history` 的 `a` 扩展为「动作 + 元素语义」，`r` 固定为 `ok` / `FAILED:` / `DENIED:` / `DECLINED` / `parse_error:` 并可能追加 `NO EFFECT:`；§5.5 文法补 `select #N "option"`、`append "text"`、`append #N "text"`；§6.1 的 caps 与 history 示例更新；§6.2 history token 估算上调到 120–260 | 客户端新增下拉选择、追加文本、失败原因与无变化反馈，服务端文法与提示词必须能生成并呈现这些行 |
| 2026-12-17 | §6.1 的 `[system]` 补 `select` / `append` / `type #N` 三条语义：下拉的选项文字来源、追加保留原内容、`type #N` 替换选中内容；§6.2 的 system + grammar + caps 估算由 500–700 上调到 600–850 | 客户端 stepbench 上 `select-week` 12 次 0 让步，8 次字面指令探测 0 次生成 `select`，`append` 同样未被生成；补语义后同一套 manifest 20/20 通过 |
| 2026-12-18 | §2 补充客户端/服务端职责边界与架构时序引用 | 明确网关降级后的两端分工，与客户端拓扑图保持一致 |
| 2026-12-18 | v0.5：服务端降级为原始模型推理网关，唯一推理接口 `POST /v1/chat/completions`，移除 `/v1/step` `/v1/plan` `/v1/verify`；重写 §1–§7、§9–§13；提示词装配、`done` 校验、重试与无进展处理迁客户端；新增字段白名单、`guided_grammar` → `structured_outputs.grammar` 映射、图片/请求体/`max_tokens` 限制、SSE 流内 error 与错误码/重试表 | 客户端接管提示词、动作解析与校验，服务端只提供原始模型调用（CLIENT-HANDOFF v1） |
| 2026-12-18 | §4.2 / §5.3 / §6 / §6.1 / §7 / §11 同步客户端默认参数：动作生成 `max_tokens` 320、`prompt.max_elements` 120、notes ≤ 800 字符、`done` 校验不再因本会话无动作跳过 | 客户端提示词与配置默认值更新后，跨端文档参数引用保持一致 |
| 2026-12-18 | §4.2 / §5.3 / §6 / §6.1 同步客户端 `prompt.max_tokens` 默认值 320 → 512（动作生成输出上限、token 预算输出上限） | 客户端多条目 `say` 总结被 320 token 截断导致空回复，客户端默认值上调后跨端参数引用保持一致 |
| 2026-12-18 | §7 同步客户端 `done` 校验的 `actions` 取会话动作尾部 24 条（原 8 条） | 跨应用多步骤任务中 8 条动作记录看不到早期步骤，客户端扩到 24 条后文档引用保持一致 |
| 2026-12-28 | §4.2 `model` 字段说明补充客户端端点差异（local 不发送、cloud 发送 `transport.cloud.model`） | 客户端新增可切换云端点后，跨端文档注明字段来源，服务端白名单与行为不变 |
| 2026-12-28 | 客户端完整任务基准更名为 arenabench：§6.2、§12 的评测引用同步改为 arenabench | 与客户端 `docs/bench.md` 的 stepbench / arenabench 命名保持一致 |
| 2026-12-28 | §6 注明动作生成截图可由客户端按 `prompt.coordinate_grid` 在本地叠加坐标网格（宽高与坐标系不变），`system` 规则补网格刻度说明与画布提示词消融（移除固定坐标示例、落水按最新截图重新对齐、截图到动作延迟提醒）；跨端 API/图片字段契约不变，服务端原样转发 | 客户端低成本画布优化：可选截图坐标网格 + 系统提示词消融，服务端无需改动 |
| 2026-12-28 | §6 注明客户端 `[notes]` 可包含本地事件日志生成的观察注记（`观察：游戏事件：…`），服务端按普通文本原样转发；跨端 API 与字段契约不变 | 客户端新增 arenabench 状态事件反馈，仅在本地提示词 notes 中注入，无服务端改动 |
| 2026-12-28 | §6 注明客户端本地 `loop.drift_compensation` / `loop.drift_compensation_max_px` 配置（默认关闭）只在客户端执行坐标动作前做本地帧平移补偿，不改变跨端消息、图像与服务端 API 契约 | 客户端新增坐标动作执行前屏幕漂移补偿能力，需在两份骨架文档同步配置键与行为说明 |
| 2026-12-28 | §7 同步客户端 `done` 文本守卫与加强后的校验提示词：命中否定结论时客户端在发校验请求前直接驳回（`FAILED: rejected_done`、notes 前置 `结论自相矛盾：…`、与 verify reject 共用 `blockedDones` 计数，达上限 `failed` 原因 `done rejected N times`）；校验提示词要求截图显示未过关/失败/结算未达标/超时或结果明显未出现时输出 `reject`，不得因动作记录结束或模型自称完成输出 `ok`；跨端 API 字段与请求结构不变 | 客户端新增 `DoneGuard.swift` 与 `Prompt.swift` 校验规则，服务端仍只透传请求，契约同步说明 `done` 校验前置守卫行为 |
| 2026-12-28 | §7 同步客户端系统提示词与 `DoneGuard` 去 case 耦合：`stepRules` 删除具体 case 的画布/游戏文案，仅保留通用 `drag` 曲线能力与截图到动作延迟提醒；`DoneGuard` 命中词表移除 case 专属词 `落水过多`；跨端 API 字段、请求结构、系统提示词装配结构不变 | owner 要求系统提示词不得与具体 case 耦合，case 规则仅保留在 arenabench manifest 任务文本中 |
| 2026-12-29 | §4.2 / §5.2 / §5.3 / §5.7 / §6 / §11 / §13.6 同步客户端新增 `prompt.thinking`（默认 `false`）与 `prompt.coordinate_grid_interval`（默认 100）：动作生成请求的 `chat_template_kwargs.enable_thinking` 跟随 `prompt.thinking`，`done` 校验请求恒为 `false`；动作生成截图坐标网格按 `coordinate_grid_interval` 绘制，服务端原样转发图片；跨端 API 字段、请求结构与白名单不变 | 客户端将感知与推理参数化，默认行为与旧版一致，服务端无需改动 |
| 2026-12-29 | §4.2 / §4.4 / §6.1 / §13.6 同步客户端 `prompt.max_tokens` 校验范围 1–512 → 1–8192（默认 512，thinking 开启时建议调大），网关 `max_tokens` 上限与验收用例同步为 8192 / `max_tokens=8193` 返回 400；API 字段与白名单不变 | 真实 qwen 端点开启 `prompt.thinking` 时 512 token 被思考过程耗尽导致 `content` 为空，客户端放宽动作生成输出上限后跨端限制同步 |
| 2026-12-29 | §6 同步客户端 `stepRules` 新增的通用目标优化规则：任务文本提及评分/等级/排名/可选收集物或加分项或要求高分时，在完成全部必选要求的前提下主动争取可选加分与额外目标、优化结果质量，不只满足最低通过条件；可选目标有失败风险时不影响必选目标，措辞不含具体 case 名词；跨端 API 字段、请求结构与白名单不变，服务端原样转发 | 高分辨率配置下视觉关卡只做刚好能过的最少动作、不争取任务文本提到的可选加分目标，客户端新增完全通用的目标优化规则 |
| 2026-12-29 | §4.2 / §5.3 / §6 / §7 同步客户端新增可选配置 `loop.coordinate_refinement`（默认 `false`）与 `loop.coordinate_refinement_radius`（默认 240）：单点像素坐标动作执行前客户端额外发一次非流式坐标精修请求（`temperature=0`、`max_tokens=32`、`enable_thinking=false`、1 张局部裁剪放大图、独立 `guided_grammar` 只允许 `keep` 或两个整数），解析失败或 4 s 超时静默回退原坐标；跨端 API 字段、请求结构与白名单不变，服务端原样透传 | 客户端新增框架级像素坐标二次确认能力，需在跨端文档同步新增调用点、采样参数与服务端透传语义 |
| 2026-12-29 | §4.2 / §5.3 / §6 / §7 同步客户端坐标精修扩展到 `drag` 起点与终点：`loop.coordinate_refinement=true` 时 `drag`（含多点）两端各发 1 次非流式精修请求并并行发出（一次动作最多 2 次，单次请求仍为通用 system + user 文本 + 1 张局部裁剪放大图，采样参数与 `guided_grammar` 不变），中间点不精修，失败/超时按端点独立回退；跨端 API 字段、请求结构与白名单不变，服务端原样透传 | 客户端回测发现拖拽类动作未触发坐标精修，需在跨端文档同步新增调用点与并行请求语义 |
| 2026-12-29 | §6 说明客户端 `[elements]` 末尾可含应用菜单栏顶层项与已展开菜单项（`menubaritem` / `menuitem`），仅在客户端本地 AX 提取；跨端 API 字段、请求结构与白名单不变 | 客户端元素表补菜单栏与已展开菜单项，服务端仅透传提示词文本 |
| 2026-12-29 | §6 同步客户端 `stepRules` 新增的通用终端、文件产出、长面板与重复失败自纠错规则（终端一次一条单行命令并先确认路径、命令失败先读输出再换方法；`say` 仅是笔记、须实际产出并验证文件后才能 `done`；长列表面板用键盘/搜索定位或在终端一次完成；每步输出动作、连续两步无变化时换方式且不原样重发）；跨端 API 字段、请求结构与白名单不变，服务端原样转发 | 失败会话复盘显示模型在终端路径臆测与重复命令、重复点击无变化、只 `say` 不产出文件、长字体面板盲目点击与空响应等通用稳健性缺口，客户端补充应用级通用规则 |
| 2027-01-01 | §7 同步客户端通用 `done` 守卫加固：`DoneGuard.negativeConclusion(in:)` 新增仅在缺少成功标记时判负的结算语境词（`游戏结束`/`游戏已结束`/`游戏已经结束`/`本局结束`/`本局已结束`/`本局已经结束`/`本回合结束`/`本回合已结束`/`本回合已经结束`/`本轮结束`/`本轮已结束`/`本轮已经结束`/`结算`，英文 `game over`/`game ended`）与未满分指标（`正确率`/`准确率`/`得分` a/b 且 a<b，英文 `accuracy`/`score`/`scored` a/b 且 a<b，成功标记补充 `已通关`/`结算成功`）；`DoneGuard.requiresSuccessEvidence(in:)` 对缺少成功标记的指标/结算型 `done` 即使 `loop.verify_before_done=false` 也触发 `done` 校验且仅 `ok` 通过，`reject`/`unknown`/无结论/请求异常按 `verify_failed` 驳回；校验提示词补规则：即使任务只要求看到结算或结果画面就停下，画面显示未过关/失败/未达标或结果指标明显未达任务要求也必须 `reject`，`ok` 必须引用截图或动作记录中的明确完成证据，证据不足输出 `unknown`；跨端 API 字段、请求结构与白名单不变，服务端原样透传 | 客户端 `arena-a1-cups-l1` `falseDone=1`：模型 `done` 文本「游戏已结束，结算画面显示：得分 45/300，正确率 1/5，…5 轮已全部完成。」既无连写「游戏结束」也无未过关字样，旧守卫与 verify 均未拦下；同步客户端实现说明，服务端无需改动 |
| 2027-01-01 | §7 同步客户端修复得分指标误伤：`DoneGuard` 的未满分指标与 `requiresSuccessEvidence` 不再包含 `得分`/`score`/`scored` a/b（b 为满分或加分上限，不单独判负、不触发强制 verify），仅 `正确率`/`准确率` a/b（a<b）与英文 `accuracy` a/b（a<b）判负，正确率/结算语境型 `done` 仍按 `verify_failed` 严格校验；校验提示词改为任务要求达成的结果指标（如正确率）明显未达任务要求时必须 `reject`，仅展示得分 a/b 不能单独判为未完成；跨端 API 字段、请求结构与白名单不变，服务端原样透传 | 与客户端 `DoneGuard` / `Prompt` 修复保持文档一致，服务端无改动 |
