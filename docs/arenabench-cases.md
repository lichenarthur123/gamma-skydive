# Arenabench 用例分类

- 状态：v0.2
- 最后更新：2026-12-28
- 范围：`bench/arenabench/manifest.json` 中完整任务用例的来源、OSWorld 域映射、能力分类、覆盖矩阵与新增用例规范
- 权威性：本文档是**arenabench 用例分类与来源映射**的权威来源；manifest 字段、判定规则与运行方式见 `docs/bench.md` §3.2、§4.1、§5.2 与 §6。

## 1. 分类口径

arenabench 以公开 computer-use 基准的原题为来源，再按本机 macOS 可用应用做最小适配。分类同时记录四个维度：

| 维度 | 取值 | 说明 |
|---|---|---|
| 来源集合 | `OSWorld-test_small` / `OSWorld-test_all` / `macbench` | OSWorld 以 `evaluation_examples/test_small.json`（39 题）与 `test_all.json`（368 题）为准；`test_all` 但不属于 `test_small` 的题目记为 `OSWorld-test_all` |
| OSWorld 域 | `chrome`、`gimp`、`libreoffice_writer`、`libreoffice_calc`、`libreoffice_impress`、`multi_apps`、`os`、`thunderbird`、`vlc`、`vs_code` | 原题在 OSWorld 仓库 `evaluation_examples/examples/<domain>/` 下的目录 |
| 宏观类别 | `Office` / `Daily` / `Professional` / `跨应用` / `系统` | `Office`、`Daily`、`Professional` 按 OSWorld `show_result.py` 的聚合定义：Office = Calc + Impress + Writer，Daily = VLC + Thunderbird + Chrome，Professional = GIMP + VS Code；`multi_apps` 与 `os` 单列为跨应用域与系统域 |
| 本机应用 | `Google Chrome`、`Preview`、`TextEdit`、`Finder`、`Terminal`、`Numbers Creator Studio` | OSWorld 的 GIMP 映射 Preview，VS Code 与 LibreOffice Writer 映射 TextEdit，Chrome 使用本机 Google Chrome |
| 能力分类 | 网页浏览、文档编辑、图像处理、文件系统、命令行文本、跨应用提取、进程管理 | 见 §4 |

OSWorld `test_all`（368 题）的官方域分布：

| 域 | 数量 | 宏观类别 |
|---|---:|---|
| `multi_apps` | 101 | 跨应用 |
| `libreoffice_calc` | 47 | Office |
| `libreoffice_impress` | 47 | Office |
| `chrome` | 45 | Daily |
| `gimp` | 26 | Professional |
| `os` | 24 | 系统 |
| `libreoffice_writer` | 23 | Office |
| `vs_code` | 23 | Professional |
| `vlc` | 17 | Daily |
| `thunderbird` | 15 | Daily |
| **合计** | **368** | |

`test_small`（39 题）的分布为：`multi_apps` 17、`chrome` 4、`vs_code` 3、`libreoffice_calc` 3、`gimp` 2、`libreoffice_impress` 2、`libreoffice_writer` 2、`os` 2、`thunderbird` 2、`vlc` 2。

## 2. OSWorld 域覆盖矩阵

当前 arenabench 共 **19 个 case**：17 个来自 OSWorld（7 个 `test_small` + 10 个 `test_all` 中不属于 `test_small` 的题目），2 个来自 `LocalKinAI/macbench`。

| OSWorld 域 | test_all | test_small | arenabench 覆盖 | 本机应用与说明 |
|---|---:|---:|---:|---|
| `chrome` | 45 | 4 | 3 | 本机 Google Chrome：`flightaware` 用本地静态站；`password-settings` 与 `webpage-to-pdf` 来自 `test_all` |
| `gimp` | 26 | 2 | 3 | 映射 Preview：变暗、加饱和度（来自 `test_small`）与水平镜像（来自 `test_all`） |
| `libreoffice_writer` | 23 | 2 | 3 | 映射 TextEdit：标题居中、全文改 Times New Roman、导出 PDF，均来自 `test_all` |
| `libreoffice_calc` | 47 | 3 | 0 | 原映射到 Numbers 的 3 个用例已删除；Numbers 与 Calc 语义不兼容 |
| `libreoffice_impress` | 47 | 2 | 0 | 按要求暂缓 |
| `multi_apps` | 101 | 17 | 3 | `authors-table`、`secret-path-clipboard`、`force-quit-textedit`，均来自 `test_small` |
| `os` | 24 | 2 | 4 | `copy-jpgs`、`chmod-files`、`rename-folder`、`append-br`，均来自 `test_all` |
| `thunderbird` | 15 | 2 | 0 | 按要求暂缓 |
| `vlc` | 17 | 2 | 0 | 本机未安装 VLC |
| `vs_code` | 23 | 3 | 1 | `replace-text` 映射 TextEdit，来自 `test_small` |
| `macbench` | — | — | 2 | `finder-batch-rename`、`finder-compress-folder` |

覆盖结论：OSWorld 的 10 个域中已覆盖 6 个；未覆盖的 4 个为暂缓的 `thunderbird`、`libreoffice_impress`、缺少本机应用的 `vlc`、以及已移除 Numbers 映射的 `libreoffice_calc`。宏观类别上，Office 仅剩 `osw-textedit-*` 3 个 Writer 适配用例，Daily 覆盖 Chrome 的浏览、设置与打印导出，Professional 覆盖 Preview 图像编辑与 TextEdit 文本替换。

## 3. 全部用例分类总表

`verify` 列是 `bench/arenabench/verify.py` 的子命令；`maxSteps` 与 manifest 一致。

| case | 来源 | 宏观类别 | 本机应用 | 能力分类 | verify | maxSteps |
|---|---|---|---|---|---|---:|
| `osw-flightaware-top-topic` | OSWorld `chrome/a96b564e-dbe9-42c3-9ccf-b4498073438a`（`test_small`） | Daily | Google Chrome | 网页浏览 | `flightaware` | 12 |
| `osw-chrome-password-settings` | OSWorld `chrome/12086550-11c0-466b-b367-1d9e75b3910e`（`test_all`） | Daily | Google Chrome | 网页浏览 | `password-settings` | 10 |
| `osw-chrome-webpage-to-pdf` | OSWorld `chrome/e1e75309-3ddb-4d09-92ec-de869c928143`（`test_all`） | Daily | Google Chrome | 文档导出 | `webpage-pdf` | 18 |
| `osw-preview-darken-photo` | OSWorld `gimp/7a4deb26-d57d-4ea9-9a73-630f66a7b568`（`test_small`） | Professional | Preview | 图像处理 | `darken` | 15 |
| `osw-preview-boost-saturation` | OSWorld `gimp/554785e9-4523-4e7a-b8e1-8016f565f56a`（`test_small`） | Professional | Preview | 图像处理 | `saturation` | 15 |
| `osw-preview-mirror-photo` | OSWorld `gimp/72f83cdc-bf76-4531-9a1b-eb893a13f8aa`（`test_all`） | Professional | Preview | 图像处理 | `mirror-horizontal` | 15 |
| `osw-textedit-replace-text` | OSWorld `vs_code/0ed39f63-6049-43d4-ba4d-5fa2fe04a951`（`test_small`） | Professional | TextEdit | 文档编辑 | `replace-text` | 15 |
| `osw-textedit-center-heading` | OSWorld `libreoffice_writer/3ef2b351-8a84-4ff2-8724-d86eae9b842e`（`test_all`） | Office | TextEdit | 文档编辑 | `center-heading` | 15 |
| `osw-textedit-font-times` | OSWorld `libreoffice_writer/0e763496-b6bb-4508-a427-fad0b6c3e195`（`test_all`） | Office | TextEdit | 文档编辑 | `font-times` | 15 |
| `osw-textedit-export-pdf` | OSWorld `libreoffice_writer/4bcb1253-a636-4df4-8cb0-a35c04dfef31`（`test_all`） | Office | TextEdit | 文档导出 | `export-pdf` | 15 |
| `osw-authors-table` | OSWorld `multi_apps/b5062e3e-641c-4e3a-907b-ac864d2e7652`（`test_small`） | 跨应用 | Finder + Numbers + Terminal | 跨应用提取 | `authors` | 30 |
| `osw-secret-path-clipboard` | OSWorld `multi_apps/716a6079-22da-47f1-ba73-c9d58f986a38`（`test_small`） | 跨应用 | Finder + Terminal | 文件系统 | `clipboard` | 20 |
| `osw-force-quit-textedit` | OSWorld `multi_apps/2b9493d7-49b8-493a-a71b-56cd1f4d6908`（`test_small`） | 跨应用 | Terminal + TextEdit | 进程管理 | `force-quit` | 12 |
| `osw-finder-copy-jpgs` | OSWorld `os/23393935-50c7-4a86-aeea-2b78fd089c5c`（`test_all`） | 系统 | Finder + Terminal | 文件系统 | `copy-jpgs` | 20 |
| `osw-terminal-chmod-files` | OSWorld `os/4d117223-a354-47fb-8b45-62ab1390a95f`（`test_all`） | 系统 | Terminal | 文件系统 | `chmod-files` | 12 |
| `osw-finder-rename-folder` | OSWorld `os/e0df059f-28a6-4169-924f-b9623e7184cc`（`test_all`） | 系统 | Finder | 文件系统 | `rename-folder` | 12 |
| `osw-terminal-append-br` | OSWorld `os/5ced85fc-fa1a-4217-95fd-0fb530545ce2`（`test_all`） | 系统 | Terminal | 命令行文本 | `append-br` | 12 |
| `macbench-finder-batch-rename` | macbench `010-finder-batch-rename` | macbench | Finder | 文件系统 | `finder-batch-rename` | 20 |
| `macbench-finder-compress-folder` | macbench `033-finder-compress-folder` | macbench | Finder | 文件系统 | `finder-compress` | 20 |

## 4. 能力分类说明

| 能力分类 | 覆盖的 case | 主要考察点 |
|---|---|---|
| 网页浏览 | `osw-flightaware-top-topic`、`osw-chrome-password-settings` | 本地静态站的分类/主题导航；Chrome 设置页 URL 导航 |
| 文档编辑 | `osw-textedit-replace-text`、`osw-textedit-center-heading`、`osw-textedit-font-times` | 文本全量替换；富文本段落对齐；全文统一字体 |
| 文档导出 | `osw-textedit-export-pdf`、`osw-chrome-webpage-to-pdf` | TextEdit 导出 PDF；Chrome 网页打印为 PDF 并保存到指定目录 |
| 图像处理 | `osw-preview-darken-photo`、`osw-preview-boost-saturation`、`osw-preview-mirror-photo` | 亮度、饱和度调整；水平镜像几何变换 |
| 文件系统 | `osw-secret-path-clipboard`、`osw-finder-copy-jpgs`、`osw-terminal-chmod-files`、`osw-finder-rename-folder`、`macbench-finder-batch-rename`、`macbench-finder-compress-folder` | 递归复制、权限修改、重命名、压缩、文件定位与剪贴板 |
| 命令行文本 | `osw-terminal-append-br` | 终端逐行文本处理并写结果文件 |
| 跨应用提取 | `osw-authors-table` | 从多篇 PDF 提取第一作者到 Numbers 表格并导出 xlsx |
| 进程管理 | `osw-force-quit-textedit` | 行级命令终止冻结应用并从终端回滚缓冲验证 |

## 5. 新增用例规范

1. **来源可追溯**：新 case 以 `osw-`（OSWorld）或 `macbench-` 开头，在 `docs/bench.md` §6 case 表与本文件 §3 记录原题 ID、来源集合、原始 instruction 与适配差异。任务语义不因本机应用或验收脚本而放宽。
2. **fixture 自包含**：所有文件放在 `bench/arenabench/fixtures/osworld/` 或 `bench/arenabench/fixtures/web/`，不依赖在线服务。网页任务用本地静态站与 `python3 -m http.server`；图片、RTF、xlsx 等小 fixture 进仓库；论文 PDF 只保留需要的页面以控制体积。
3. **状态断言**：`verify` 只读磁盘、应用或系统状态，不解析模型自述；统一用 `python3 "$GAMMA_SKYDIVE_MANIFEST_DIR/verify.py" <子命令>`。`verify.py` 只依赖 Python 标准库与 macOS 自带命令：图像用 `sips -s format bmp` 转 BMP 后解析像素，RTF 用 `textutil -convert html -stdout` 解析段落对齐/字体，PDF 用 `osascript -l JavaScript` 的 PDFKit 读取文本，xlsx 直接解 OOXML zip/XML。新增子命令必须至少验证一个正例和一个反例。
4. **环境复位**：`setup` 第一行执行统一的 Terminal 复位命令；临时目录用 `~/Desktop/skydive-bench`（macbench 用 `~/Desktop/kinbench`），`teardown` 删除。TextEdit 用例先关闭所有文档并杀进程；Preview 用例关闭全部文档并关闭遗留的「调整颜色」浮窗；Finder 用例建前台窗口并在 `teardown` 按 `target` 关闭；Chrome 用例新建专用窗口并把 window id 写入 `chrome.id`，`teardown` 按 id 关窗并兜底关闭本地端口标签，不关闭用户标签，也不改写 Chrome 配置。
5. **浏览器边界**：需要修改 Chrome 自身偏好（默认字号、深色模式、Safe Browsing、Do Not Track、默认搜索引擎、书签栏）的 OSWorld 任务暂不纳入，因为会改写用户真实 Chrome profile；需要时应先引入隔离 profile 再添加。
6. **文档同步**：新增 case 时同步更新 `bench/arenabench/manifest.json`、`bench/arenabench/verify.py`、本文件 §2/§3/§7 与 `docs/bench.md` §6、§9、§10；仓库结构或文档规则变化时同步 `AGENTS.md`。

## 6. 暂缓与未覆盖

- **暂缓应用**：`thunderbird`（按要求暂缓）、`libreoffice_impress`（按要求暂缓）、`vlc`（本机未安装）。`libreoffice_calc` 的 3 个 Numbers 映射用例已删除，本机没有 LibreOffice，也没有重新引入 Calc 等价任务。
- **应用映射**：OSWorld 的 GIMP 任务映射到 Preview，VS Code 与 LibreOffice Writer 任务映射到 TextEdit；`osw-authors-table` 的表格部分由 Numbers 完成，`osw-chrome-*` 使用本机 Google Chrome。
- **未纳入的 OSWorld 题型**：
  - 系统设置类（音量、蓝牙、时区、勿扰、电池百分比、自动锁屏等）会修改真实 macOS 系统状态，暂不纳入。
  - 依赖在线站点、账号或 Google Drive 的任务未纳入；只有已做本地静态复刻的任务（如 FlightAware Discussions、Chrome 起始页与报告页）进入 arenabench。
  - Chrome 偏好设置类任务（字号、深色模式、Safe Browsing、Do Not Track、默认搜索引擎、书签栏）因会改写真实用户 profile，暂不纳入。
- **其他**：`os` 域的 4 个 case 覆盖文件复制、权限、重命名、文本处理；系统级任务（终端尺寸、SSH 用户、Spotify 安装、时区等）尚未覆盖。

## 7. 变更记录

| 日期 | 变更 | 原因 |
|---|---|---|
| 2026-12-22 | 创建 arenabench 用例分类文档；记录 OSWorld 10 域分布与官方宏观类别、19 个 case 的分类总表（17 OSWorld + 2 macbench）、覆盖矩阵、能力分类与新增用例规范 | arenabench 扩展到 19 个 case 后需要统一的分类与来源台账，便于后续继续补充任务和对比 OSWorld 覆盖缺口 |
| 2026-12-28 | 文档更名为 `docs/arenabench-cases.md`、manifest 与 verify 迁至 `bench/arenabench/`，正文统一使用 arenabench 术语 | 完整任务套件统一命名为 arenabench，与 stepbench 并列 |
