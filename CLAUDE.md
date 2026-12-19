# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## 项目

MuxPod：在 Android 手机上通过 SSH 查看和控制远程 tmux 会话的 Flutter 应用。

本仓库是 `moezakura/mux-pod` 的 fork：`upstream` 指向原仓库，`origin` 是 `fox007xp/mux-pod-fred`。fork 在上游基础上加了简体中文界面、终端输入框语音输入、更快的断线重连，详见 `README.md`。

## 工具链与命令

Flutter 版本固定为 **3.44.9**（`.mise.toml`、CI、release workflow）。README 记录 3.50.3 下未改动的测试就会失败。本机 PATH 上的 `flutter` 是 3.41.6 / Dart 3.11.4，跑不了本项目（依赖解析会失败）。可用的 3.44.9 在 `~/sdks/3.44.9/flutter/bin/flutter`（Dart 3.12.2）；依赖已解析在 `.dart_tool/`，加 `--no-pub` 可直接跑。下面的命令都把这个路径当作 `flutter`。

```bash
flutter pub get        # 同时重新生成 lib/l10n/app_localizations*.dart（已 gitignore）
flutter analyze
dart format --output=none --set-exit-if-changed .    # CI 的格式门禁

flutter test                                  # 全量，含 repro / live-sshd 标签
flutter test --exclude-tags=repro             # CI 的跑法
flutter test test/services/tmux/parsers/session_parser_test.dart
flutter test test/services/tmux/parsers/session_parser_test.dart --plain-name '用例名'
make test                                     # = flutter test --exclude-tags=live-sshd
make test-live-sshd                           # live-sshd 用例，跑在一次性 Docker sshd 上（需要 docker）

make run                                      # flutter run --dart-define=GIT_REF=分支@短哈希
flutter build apk --release --dart-define=UPDATE_REPO=fox007xp/mux-pod-fred
make build-apk                                # release APK；签名需要 android/key.properties 与 android/app/upload-keystore.jks（都已 gitignore）

dart run tool/generate_herdr_protocols.dart [--check]   # 由 tools/herdr-protocols.json 生成协议常量
```

测试标签（`dart_test.yaml`）：

- `repro`：`test/repro/` 下的复现用例，默认连本机 `127.0.0.1:22`，私钥默认 `/tmp/bugfix-repro-key`。没有这套环境就会失败。`make test` 不排除它，CI 排除。
- `live-sshd`：需要真实 sshd。`scripts/run-live-sshd-tests.sh` 起一个一次性 Docker sshd 并注入 `REPRO_SSH_*` 环境变量。

发布与 CI：

- 推送 `v*` 标签触发 `release.yml`：版本号取自标签，注入 `APP_VERSION` / `GIT_REF` / `UPDATE_REPO`，发布 `app-release.apk` 和 `app-release.apk.sha256`。
- `ci.yml`（push main / PR）跑：格式检查、协议生成校验、`analyze`、test（排除 `repro`）、debug APK、debug iOS、herdr-caret-helper 的 Rust 测试与可复现构建校验。

编译期 `dart-define`：

| 变量 | 作用 | 读取处 |
|---|---|---|
| `GIT_REF` | 版本显示的回退值 | `lib/services/version_info.dart` |
| `APP_VERSION` | 版本显示的优先值；非空即视为 release 构建（自动检查更新默认开启） | `version_info.dart`、`features/updater/update_source.dart` |
| `UPDATE_REPO` | 应用内更新读哪个 GitHub 仓库的 Releases（默认 `moezakura/mux-pod`） | `update_source.dart` |
| `UPDATE_APK_ASSET` | APK 资产文件名（默认 `app-release.apk`） | 同上 |
| `UPDATE_CERT_SHA256` | 额外固定签名证书指纹 | 同上 |

## 架构

### 分层

`screens/` → `providers/` → `services/`，反向依赖为零（`services/`、`providers/` 不 import `screens/`）。`lib/navigation/` 是不 import `screens/` 的中立模块，tab 状态放这里以避免屏幕间循环引用。`lib/features/updater/` 是独立功能块，接入点列在 `updater.dart` 头部（其中 `update_search.dart` 引用了 `screens/settings/search/`，并非完全隔离）。

### 多路复用后端抽象（tmux / herdr）

- `Connection.multiplexer`（`MultiplexerConfig`：`backend` + `executablePath`）决定用哪个后端。旧的 `tmuxPath` 字段由 `services/connection/connection_migration.dart` 在启动时迁移。
- `services/backend/` 是后端无关的 domain：`MultiplexerSession/Window/Pane`、`PaneContentReader`（返回 `MultiplexerPaneSnapshot`）、`PaneFrameReader`（把 content、geometry、caret、hyperlinks 合成为 `PaneFrame`）、`PaneWriter`（按键、滚动、尺寸等写操作）、`PaneReadRequest`（用 `live` / `scrollback` 目的加 `maxLines` 取代 tmux 的负数魔法值）、`PaneHistoryPolicyResolver`。
- tmux 实现（`services/tmux/`）：`tmuxFacade` 单例实现 `TmuxContract`，调用链是 `ops/` → `exec/command_runner.dart` → `TmuxCommandExecutor`。命令字符串在 `commands/` 拼装，输出在 `parsers/` 解析。`TmuxPaneContentReader`、`TmuxPaneWriter` 实现 domain 接口。
- herdr 实现（`services/herdr/`）：`HerdrAdapter` 包一个 `BackendAdapter`，以 CLI 先行方式执行 `herdr ... --json`。读走 `HerdrReadClient`（preflight 校验 protocol 不低于 17）加 `HerdrSnapshotCache`，写走 `HerdrMutationClient`。实验功能（光标位置、OSC 8 超链接）依赖随包分发的 Rust helper：源码在 `tools/herdr-caret-helper`，静态 musl 二进制在 `assets/herdr-caret-helper/`，manifest 记录 size 与 sha256，CI 会重编译比对。
- 协议版本只有一个来源 `tools/herdr-protocols.json`，生成 `lib/services/herdr/herdr_protocols.g.dart` 和 `tools/herdr-caret-helper/src/protocols.rs`。改了 json 必须重跑生成器，否则 CI 的 `--check` 失败。
- 兼容命名：`TmuxBackend` 是 `BackendAdapter` 的 typedef，`TmuxInputTransport`、`TmuxTransportException` 是对应 backend 类型的别名。`SshClient` 实现 `BackendAdapter`。

### SSH 层（`services/ssh/`）

`SshClient` 是 composition root，自身只做接线，状态、事件、资源各有单一所有者：

- `SshConnectionStateController` 持有状态和 `connectionStateStream`；`SshEventBroker` 分发 `SshEvents`；`SshResourceManager` 登记 socket、client、session、SFTP、PTY、订阅和两条持久 shell，`disposeAll` 是唯一的清理点。
- `SshConnector` 负责拨号、认证、主机密钥校验；配置了 `proxy` 时经 `SshProxyTunneler` 走跳板机。
- `SshShellManager` 持有两条持久 shell：轮询用和输入专用。`PersistentShell` 用每实例随机 nonce 的起止标记切分输出，命令状态按 `PendingShellCommand` 隔离，超时会丢弃 shell，避免旧命令的迟到帧串进新命令。
- `SshCommandExecutor` 按 `CommandRequest.transport`（`ephemeralOnly` / `persistentPreferred` / `persistentOnly`）和 `output`（`outputOnly` / `exitCode` / `separatedOutput`）路由。超时后不会自动重跑，防止 mutation 重复执行。

### 状态管理（`providers/`）

Riverpod 3，手写 `Notifier` / `NotifierProvider`，不用 codegen。

- 一个 Notifier 按职责拆成 model、state、storage、notifier、selectors 多个文件。`connection_provider.dart`、`active_session_provider.dart` 只是 re-export 的兼容层，没有逻辑。
- `SshNotifier` 是门面：连接编排在 `ssh_connection_orchestrator.dart`，退避与网络策略在 `ssh_reconnect_policy.dart`（指数退避 1 秒 ×1.5，上限 30 秒，无限重试；离线暂停、恢复即重试）。fork 的改动是：任何网络变化（VPN 上下线、Wi-Fi 切移动网络）都让重连中的连接立即重试，回到前台且已断开时立即重连，拨号超时从 30 秒降到 10 秒。
- 设置的持久化在 `settings_persistence.dart`，设备侧生效（朝向、刷新率）在 `settings_platform_applier.dart`。

### 终端屏幕（`screens/terminal/`）

全仓库最复杂的部分，按领域拆分，root 只做装配：

- `terminal_screen.dart` 是公开 API 加 root State（key、生命周期、dispose 顺序、测试钩子）。约 40 个测试文件 import 它，公开签名不要动。
- `terminal_root_bindings.dart` 的 `TerminalScreenAdapter` 创建协作对象并组装 `SessionEnv`（外部依赖束）。port 实现集中在 `terminal_screen_ports.dart`。依赖方向是 root → adapter → ports ← session / herdr / input。
- `session/`：`SessionRuntimeController`（poll 定时器、reader/writer 指针、`viewNotifier`）→ `SessionPollEngine`（一次轮询）→ `SessionViewPipeline`（16 毫秒帧节流，唯一写 `viewNotifier` 的地方）→ `AnsiTerminalView` / `AnsiTextView` 渲染。
- 这里没有终端模拟器：内容来自 `capture-pane`（tmux）或 `pane read`（herdr），`services/terminal/ansi_*` 把带 ANSI 的文本解析成 `TextSpan`。轮询是自适应间隔（`adaptive_polling.dart`，50 到 2000 毫秒，按连续无变化次数插值）。
- 输入（按键、滚轮、粘贴、图片）经 `input/` 的协调器，最终由 `PaneWriter` 通过输入专用持久 shell 发送。后端不支持的操作抛 `UnsupportedPaneOperationException`，执行了但状态没变抛 `PaneOperationNoopException`，UI 应据此提示，不要静默吞掉。

### 本地化（`lib/l10n/`）

- 模板是 `app_en.arb`，另有 `app_ja.arb` 和 fork 新增的 `app_zh.arb`。三份的键集合与占位符必须一致，`test/l10n/arb_consistency_test.dart` 会校验，改文案要同时改三份。
- `app_localizations*.dart` 是生成物，已 gitignore，由 `flutter pub get` / `flutter gen-l10n` 重新生成。
- Widget 里用 `context.l10n.key`。没有 `BuildContext` 的 services 和 providers 用 `l10nForLanguage(...)` 或 `lookupL10n()`，语言缓存由 `settingsProvider` 写入。

### 应用内更新（`features/updater/`）

流程是 GitHub Releases → 下载 APK → 校验 `.sha256` 和签名证书（必须与已安装应用同证书）→ 交给系统安装器。

## 仓库约定与坑

- 注释语言跟随所在文件：上游代码的注释是日文，fork 新增代码（中文、语音、重连）的注释是中文。不要顺手翻译或统一。
- `// inventory: <ID>` 标记（近千处）供 `tool/herdr-inventory/check_inventory.py` 对照 `tmux-contract-inventory.json`，不要删改。
- 不要在 `analysis_options.yaml` 里全局忽略 `deprecated_member_use_from_same_package`。个别测试用 `// ignore_for_file:` 处理。
- 已过期的文档：`docs/coding-conventions.md` 和 `docs/tmux-mobile-design-v2.md` 描述的是迁移前的 Expo / React Native / TypeScript 实现（Zustand、`src/stores`），对当前 Flutter 代码不适用。`docs/ui-guidelines.md` 的色板和底部导航与代码不一致（`lib/theme/design_colors.dart` 和 `lib/navigation/current_tab_provider.dart` 才是现状）。herdr 的现行文档是 `docs/herdr-caret-helper.md` 和 `docs/herdr-caret-snapshot-implementation-plan.md`。
- `specs/`、`.specify/` 是 Spec-Kit 产物（对应 `.claude/commands/speckit.*`）。
- 测试替身集中在 `test/helpers/`（`fake_ssh_client.dart`、`fake_tmux_notifier.dart`、`terminal_test_scaffold.dart` 等）。`test/config/` 校验 AndroidManifest 和 Info.plist 契约。
