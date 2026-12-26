# Herdr 光标位置快照获取 实现计划

## 计划元数据

- 模式：Production（作为实验功能开放，但打包分发、失败隔离与可观测性均纳入实现范围）
- 重心：L1 的用户设置与外部契约，以及 L2 的 SSH/SFTP 与 wire helper 集成
- 基线：`origin/main` 的 `6cf0d9a665e85c5f4d8f99596b88d6e3091881cf`
- worktree：`/home/mox/Projects/mux-pod/.claude/worktrees/herdr-caret-snapshot`
- branch：`feature/herdr-caret-snapshot`

### L0-a：用户决策事项

| 决策 | 在计划中的落实 |
|---|---|
| 不改造 Herdr 本体 | 实现为独立的远程 wire helper |
| 不修改正在运行的 Herdr | 只利用 socket 现有的只读观测契约 |
| 基于最新 `origin/main` | 已从上述 SHA 创建 worktree |
| 只有在设置界面显式开启时才生效 | 默认关闭（OFF）的实验设置，OFF 时不产生任何额外通信 |

### L0-b：实现判断

- 初期仅支持快照方式，不包含常驻监听。
- helper 仅支持 protocol 17/20，与常规 Herdr 兼容范围分开判定。
- helper 不支持的环境或获取失败时，保持现有显示与底部滚动逻辑。

## 目的

只有当用户在 MuxPod 设置界面显式开启实验功能时，才从辅助客户端连接 SSH 目标机上 Herdr 的 `herdr-client.sock`，通过 `SemanticFrame + TerminalAttach + ObserveTerminal` 获取当前光标位置。

初期实现的保证范围为「按需新建连接获取 1 帧的快照方式」。由于同一 socket 上的持续跟踪未能在复现实验中确认，不在范围内。

## 前提与非目标

- 不改造 Herdr 本体与正在运行的 Herdr 进程。
- 设置默认 OFF；即便开启也为 best-effort，失败时不阻塞正文显示和输入。
- 初期实现不自动回退到 TerminalAnsi 解析；失败时退回原有的 Herdr 显示方式（光标未知、首次滚到底部）。
- 不因实验功能扩大常规 Herdr 可连接的 protocol 范围，将常规功能的 protocol 判定与实验 caret codec 的支持判定分离。
- 不做同一连接的 push 监听、100ms 高频获取，也不向 Herdr API 新增方法。

## 采用架构

由于 MuxPod 无法直接连接 SSH 目标机上的 Unix socket，由 MuxPod 侧管理与 Herdr 独立的小型 wire helper。

```text
设置界面（默认 OFF）
  ↓ 开启且为 Herdr 连接
TerminalScreen / HerdrPaneFrameReader
  ↓ TTL、single-flight、pane identity 校验
HerdrCaretSnapshotReader
  ↓
HerdrCaretHelperManager
  ├─ 通过 uname 判断 SSH 目标平台/架构
  ├─ 将内置 helper 通过 SFTP 部署到 content-addressed cache
  └─ 通过临时 SSH 命令执行 1 次
        ↓
  remote helper
    ├─ 连接 herdr-client.sock
    ├─ 以 protocol 17 或 20 发送 Hello
    ├─ SemanticFrame + TerminalAttach
    ├─ ObserveTerminal{paneId}
    └─ 将首个 FrameData.cursor 以 JSONL 返回后退出
```

辅助二进制不修改 Herdr 的文件或进程。部署目录为 SSH 目标机的 `${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret/<sha256>/`，并校验文件名、权限与 SHA-256。用户关闭功能后停止新的执行。缓存清理 UI 不在初期范围内，但在说明文字和日志中写明保存位置。

## 数据模型

新增的 `HerdrCaretSnapshot` 至少包含以下字段：

- `x`, `y`：pane 内 0 起始坐标
- `visible`：Herdr 的光标显示状态
- `shape`：DECSCUSR 对应值
- `frameWidth`, `frameHeight`：用于范围校验
- `protocolVersion`：17 或 20
- `paneId`
- `capturedAt`

为区分「未知」与合法的 `(0, 0)`，snapshot 设计为可空（nullable）。超出范围的坐标不做 clamp，直接按失败处理。`visible=false` 一直保留到渲染层。

现有 tmux 路径的 `PaneFrame.cursorX/cursorY` 契约不变，向公共 frame 增加新的可选 caret snapshot 字段。仅 Herdr 路径设置新契约字段，既有 tmux 转换与测试保持不变。

## L1：外部规格

- 界面：在 Display > Terminal 增加「实验性的 Herdr 光标位置获取」开关。
- 持久化：默认值 OFF。即使旧设置数据中无此键也按 OFF 读取。
- 通信：仅在开启、Herdr 连接且终端光标显示开启时，向 SSH 目标机部署并执行 helper。
- 兼容性：OFF、不支持的操作系统/架构、未知 protocol、超时、损坏响应均退回原有行为。
- 安全性：日志中不记录 socket 路径、窗格正文、未校验的 helper stdout 内容。

## L2：改动范围

| 分类 | 改动 |
|---|---|
| API/内部契约 | 增加 `HerdrCaretSnapshotReader` 与可空 caret snapshot，保留 tmux 既有契约 |
| 界面 | 设置开关、说明文字、设置搜索、光标绘制与首次滚动 |
| DB/持久化 | SharedPreferences 增加 1 个 boolean，无需 schema migration |
| 外部 API/进程 | SSH/SFTP、远程 helper、Herdr wire protocol 17/20 |
| Job/Event | 无后台 job；增加初始显示、重连、切换 pane 时的 snapshot event |

## L3：状态与时序规则

- 初始显示：Herdr target 确定后强制获取一次。
- 切换 pane、SSH 重连、替换 Herdr adapter：更新 cache epoch，丢弃旧的 in-flight 结果并强制获取一次。
- 常规更新：仅在设置开启且 `showTerminalCursor=true` 时，正文更新且 TTL 到期才获取。初始常量为 TTL 500ms、timeout 1000ms，并通过 Podman/SSH 实测记录合理性。
- single-flight：同一 connection/pane/epoch 下同时只允许 1 个请求。
- resize：不强制触发 wire 获取，而是用新的显示尺寸重新校验并重绘持有的 snapshot；下一次正文更新若 TTL 到期再获取。
- 切换到设置 OFF 或光标显示 OFF：使缓存失效，并立即停止新的部署与执行。

## 实现阶段

### Phase 1：设置开关与实验展示

涉及文件：

- `lib/providers/settings_provider.dart`
- `lib/screens/settings/sections/display_section.dart`
- `lib/screens/settings/search/settings_search_provider.dart` 及 Display section 的搜索 descriptor
- `lib/l10n/app_en.arb`
- `lib/l10n/app_ja.arb`
- `test/helpers/fake_settings_notifier.dart`

工作项：

1. 向 `AppSettings` 添加 `experimentalHerdrCaretPositionEnabled`，默认 `false`。
2. 添加 SharedPreferences key、load、`copyWith`、setter 与保存逻辑。
3. 在 Display > Terminal 添加 SwitchListTile。
4. 标题与说明中明确写明「实验性」「仅限 Herdr」「best-effort」「失败时回退常规显示」「向 SSH 目标机部署辅助客户端」。
5. 向设置搜索添加日/英文 descriptor，不新建独立的 Experimental 分类。

完成条件：

- 新安装与老用户默认均为 OFF。
- 重启后恢复 ON/OFF 状态。
- OFF 时不发生任何 helper 部署、wire 连接或额外 SSH 命令。

### Phase 2：独立 wire helper

新增候选：

- `tools/herdr-caret-helper/`（Rust CLI）
- `assets/herdr-caret-helper/<platform>-<arch>/herdr-caret-helper`
- `assets/herdr-caret-helper/manifest.json`
- helper 专用的 fixture/测试目录

工作项：

1. 不依赖 Herdr 库，自行实现 `[u32 little-endian length][bincode 2 payload]`。
2. 显式处理 protocol 17 与 20 不同的 `ClientLaunchMode::TerminalAttach` tag。
3. 参数定为 `--socket`、`--pane`、`--protocol`、`--cols`、`--rows`、`--timeout-ms`。
4. 校验首个 Welcome 与 FrameData，将 cursor 以单行 JSON 输出到 stdout 后退出。
5. 使 payload 超限、部分帧、EOF、超时、Welcome 错误、未知 variant 均安全失败。
6. 在 CI 中可复现构建面向 Linux x86_64/aarch64 的静态或兼容性明确的产物，并把 SHA-256 记入 manifest。
7. 在 `pubspec.yaml` 中登记 manifest 与对应二进制 asset，在 CI/release 流程中校验两类产物存在且哈希一致。非 Linux 或未知架构下不破坏设置，将实验功能按不支持处理。

完成条件：

- 同一 CLI 能解码 v0.7.5 fixture（protocol 17）与 v0.8.2 fixture（protocol 20）。
- 未知 protocol 以非零退出，JSON 错误中不随意包含敏感信息或 socket 路径。
- helper 单独的 Podman 集成测试能从两个版本获取 snapshot。

### Phase 3：部署到 SSH 目标机并执行

新增候选：

- `lib/services/herdr/caret/herdr_caret_helper_manifest.dart`
- `lib/services/herdr/caret/herdr_caret_helper_manager.dart`
- `lib/services/herdr/caret/herdr_caret_command.dart`

复用现有文件：

- `lib/services/ssh/ssh_client.dart`
- `lib/services/sftp/sftp_service.dart`
- `lib/services/herdr/herdr_adapter.dart`

工作项：

1. 通过临时 SSH 执行 `uname -s`/`uname -m` 选择对应 asset。
2. 用 SFTP 上传到临时文件名，校验大小与 SHA-256 后 rename 并设为 `0700`；不关闭共享 SFTP client。
3. socket 路径使用现有 `HerdrStatus.socket`，target 直接使用 `HerdrTargetResolver` 返回的 `HerdrPane.id`（作为不透明字符串），不从 workspace/tab 编号重建。当前 fixture 的实际值为 `wN:pN`，与 `herdr_models.dart` 的 `wN:tN:pN` 注释不一致，以实际值和 protocol fixture 为准。
4. shell 参数不走字符串直接拼接，对校验了长度与控制字符的 pane ID 做 POSIX shell quoting，客户端不臆造特定 ID 格式。
5. helper stdout 限制最大长度，仅接受单行 JSON。
6. 部署与执行按 connection 做 memoize，并发请求使用 single-flight。

完成条件：

- helper 已以正确哈希存在时不重复上传。
- 能区分未知架构、不可写、不可执行、socket 权限不足、连接断开。
- 失败只关闭 caret 获取，常规 Herdr 窗格读取继续进行。

### Phase 4：快照获取服务与 frame 合成

新增候选：

- `lib/services/herdr/caret/herdr_caret_snapshot.dart`
- `lib/services/herdr/caret/herdr_caret_snapshot_reader.dart`

改动：

- `lib/services/herdr/herdr_pane_frame_reader.dart`
- `lib/services/herdr/herdr_models.dart` 或 PaneFrame 定义位置

工作项：

1. 将 `HerdrCaretSnapshotReader` 接口化，注入 helper manager。
2. 在 `HerdrPaneFrameReader.read()` 中合成正文、geometry 与 caret。
3. OFF、`showTerminalCursor=false`、不支持的 protocol 时不调用 reader。
4. 初始设 timeout 1000ms、TTL 500ms 与 single-flight；如需根据 Podman/SSH 实测修改，在同一 PR 中保留常量、依据与回归测试。
5. 在 await 前后核对 pane ID、connection/adapter identity、snapshot cache epoch，丢弃过期结果。
6. geometry 失败与 caret 成功分开独立处理。

完成条件：

- 仅成功时更新可空 cursor snapshot。
- 超时或非法值不丢失正文获取的成功结果。
- 切换窗格后不显示旧窗格的光标。

### Phase 5：绘制与滚动

改动：

- `lib/screens/terminal/terminal_screen.dart`
- `lib/screens/terminal/widgets/ansi_text_view.dart`
- 持有光标的 provider/model

工作项：

1. 将 `visible=false` 传给 `AnsiTextView`，不绘制 MuxPod 侧光标。
2. 将 `(0,0)` 视为有效坐标，未知值用 nullable 区分。
3. 将 frame 尺寸与显示内容之间的坐标转换集中在一处。
4. Herdr 的首次滚动仅在设置开启且已取得有效 snapshot 时使用 `scrollToCaret()`，其余情况照旧用 `scrollToBottom()`。
5. CJK 全角单元格、空行、行尾及相对 recent scrollback 的偏移与现有 font/cell 计算对齐。

完成条件：

- OFF 时的外观与滚动与现状完全一致。
- ON 且成功时滚动到可见光标位置；hidden 时不绘制光标。
- 获取失败或越界时不跳到左上角，回退到末尾。

### Phase 6：可观测性、文档与逐步开放

工作项：

1. debug log 记录 `disabled/unsupported/installing/ready/timeout/invalid/stale` 分类；日志不输出 socket 路径或画面内容。
2. 在设置说明与开发者文档中写明支持版本（protocol 17/20）、部署位置、删除方法和已知限制。
3. 只面向开启实验功能的用户，确认不影响崩溃率和常规连接失败率。
4. 持续跟踪另立 Issue，在 Herdr 端的推送行为得到证实前不实现。

## 测试计划

### Unit

- 设置：默认 OFF、`copyWith`、保存、reload、模拟重启恢复。
- 搜索/l10n：日/英文标题与说明、搜索结果数量、关键词。
- wire codec：protocol 17/20、Welcome、FrameData、visible/hidden、shape、截断、超限、未知类型、超时。
- helper manager：架构选择、manifest/hash、跳过上传、原子 rename、权限、shell quote、single-flight。
- snapshot reader：成功、超时、pane 消失、不支持的 protocol、非法坐标、过期丢弃。
- 渲染：`(0,0)`、hidden、越界、CJK 全角、空行、行尾之后。

### Widget/Provider

- `test/providers/settings_provider_test.dart`
- `test/screens/settings/category_display_test.dart`
- `test/screens/settings/settings_search_test.dart`
- `test/providers/settings_search_provider_test.dart`
- `test/screens/terminal/terminal_screen_herdr_test.dart`
- `test/screens/terminal/widgets/ansi_text_view_test.dart`

检查项：

- OFF 时 wire 调用为 0 次。
- 仅 ON 且成功时更新 cursor/scroll。
- 无 geometry 时也能反映 caret 成功结果。
- 获取期间切换 pane 则丢弃旧结果。
- helper 失败时窗格正文显示与输入仍继续。
- 既有「Herdr 滚到底部」测试作为默认 OFF 的回归测试保留。

### Integration

- Podman 内的 Herdr v0.7.5/protocol 17。
- Podman 内的 Herdr v0.8.2/protocol 20。
- visible/hidden、`(0,0)`、屏幕边缘、pane 消失、服务重启。
- 经 SSH + SFTP 的首次部署、缓存复用、hash 不一致时重新部署。
- 在真机或模拟器上确认 IME 候选框位置与首次滚动。

## 实现顺序与 PR 拆分

1. PR1：设置开关、UI、l10n、搜索、设置测试（暂不改变行为）。
2. PR2：wire helper、protocol 17/20 codec、fixture、Podman 集成测试、构建产物 manifest。
3. PR3：SSH/SFTP helper manager 与 snapshot reader，暂不接入 UI，先完成 service test。
4. PR4：`HerdrPaneFrameReader`、TerminalScreen、AnsiTextView 集成及回归/widget test。
5. PR5：真机验证、可观测性、文档与实验开放。

各 PR 以 Draft 创建，后续阶段引用前序阶段的契约与 fixture。在 PR2 的 helper 分发方式与支持平台确定之前，不进入 PR3 及之后阶段。

## L5：设计理由与运维

- 选择远程 helper 的理由：MuxPod 进程无法直连 SSH 目标机 Unix socket，且禁止修改 Herdr 本体。
- 选择快照方式的理由：复现实验已确认新建连接后能拿到首个 SemanticFrame，但同一连接的持续 push 无法保证。
- 选择 content-addressed 部署的理由：避免每次重复上传，同时能通过 hash 区分旧版或被篡改的二进制。
- 选择可空 snapshot 的理由：区分未获取与合法的 `(0,0)`，避免获取失败时误画到左上角。
- 回滚：关闭设置即停止额外执行。远程 cache 不影响功能停用，可按文档记录的手动步骤清除。
- 监控：debug log 只记录状态分类，不记录画面内容、socket 路径或原始 wire payload。

## 最终验收条件

- 设置 OFF 时无额外副作用、无额外通信、无显示差异。
- 设置开启且环境支持 protocol 17/20 时，能取得当前的 `x/y/visible/shape`。
- 不修改 Herdr 本体。
- helper 失败、未知 protocol、断连、过期响应不破坏常规窗格显示和输入。
- 能区分隐藏光标、未知坐标与合法的 `(0,0)`。
- `make analyze` 与 `make test` 执行成功。
- 仓库中保留 Podman 两个版本的复现步骤以及附带 SHA-256 的 fixture。
