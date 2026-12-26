# herdr-caret-helper

Herdr 连接时的实验功能（光标位置显示、OSC 8 超链接显示）所使用的 wire helper。`docs/herdr-caret-snapshot-implementation-plan.md` 是光标位置功能的实现记录。

## 目的

由于 MuxPod 进程无法直接连接 SSH 目标机上的 Unix socket，因此随包附带一个在 SSH 目标机上仅运行一次的小型辅助二进制。不对 Herdr 本体或正在运行的 Herdr 进程做任何修改。

本 helper 包含 3 个子命令：

- 省略子命令（默认行为，获取光标位置）：只利用 `herdr-client.sock` 的只读观测契约（Hello → Welcome → ObserveTerminal → 首个 FrameData）。
- `hyperlinks`（获取普通画面的超链接）：以与光标位置获取不同的绘制数据格式（见后文）利用同一套只读观测契约。
- `scrollback-links`（获取滚动缓冲区的超链接）：临时移动目标窗格的滚动位置后再恢复原位（非只读）。

## 支持版本

各子命令支持的 protocol 分别独立管理（定义来源见下）。

| protocol | Herdr 版本 | 光标位置 | 超链接 | 备注 |
|---|---|---|---|---|
| 17 | v0.7.5 | 支持 | 支持 | `ClientLaunchMode::TerminalAttach` 的 variant tag 为 1 |
| 20 | v0.8.2 | 支持 | 支持 | 因插入 `AppDirectGraphics`，`TerminalAttach` 的 tag 变为 2 |
| 22 | v0.9.1 | 支持 | 支持 | 仅实现最小 wire 子集（`Hello`/`Resize`/`ObserveTerminal`、`Welcome`/`Terminal`） |

「超链接」列是 `hyperlinks` 与 `scrollback-links` 两个子命令共同的兼容状态（两者使用相同的绘制数据获取机制）。

上表中标注为不支持的 protocol 会以 `usage_error` 非零退出。与常规的 Herdr 连接可用性判定（`HerdrAdapter.preflight`）相互独立，本 helper 的兼容判定单独决定各实验功能的有效性。

支持范围的定义来源是 `tools/herdr-protocols.json`（各子命令持有独立的列表）。修改后执行 `dart tool/generate_herdr_protocols.dart` 重新生成 Dart 与 Rust 常量。CI 通过 `--check` 检测生成物遗漏。新增支持版本时，需同时补充 Rust 对应的 wire codec、runner 和集成测试，并按以下步骤更新分发二进制与 manifest。

## 使用方法

client socket 路径由 `herdr status --json` 中的 `server.socket`（API socket，例如 `~/.config/herdr/herdr.sock`）经 `<file_stem>-client.sock` 替换推导得到（例如 `~/.config/herdr/herdr-client.sock`），规则与 Herdr 的 `derive_client_socket_from_api_socket` 相同，所有子命令通用。

### 获取光标位置（省略子命令时的默认行为）

```sh
herdr-caret-helper --socket <client-socket-path> --pane <paneId> \
  --protocol <17|20|22> --cols <n> --rows <n> --timeout-ms <n>
```

- 成功时：向 stdout 输出单行 JSON 并以 exit 0 退出。
  - 光标可见时：
    `{"cursor":{"x":75,"y":6,"visible":true,"shape":0},"frameWidth":80,"frameHeight":24,"protocolVersion":17,"paneId":"wE:p46"}`
  - 光标隐藏（如 TUI 应用）时的正常观测结果：
    `{"cursor":null,"frameWidth":80,"frameHeight":24,"protocolVersion":17,"paneId":"wE:p44"}`
- 失败时：向 stderr 输出 `{"error":"<kind>"}`（只含 kind，不包含 socket 路径、payload、屏幕内容）并以非零状态退出。
  kind 取值：`connect_failed` / `io_error` / `timeout` / `welcome_rejected` / `protocol_error` / `decode_error` / `usage_error`

### 获取超链接（普通画面，`hyperlinks` 子命令）

```sh
herdr-caret-helper hyperlinks --socket <client-socket-path> \
  --pane <paneId> --protocol <17|20|22> --cols <n> --rows <n> \
  [--api-socket <herdr-json-api-socket>] \
  --timeout-ms <n> --max-output-bytes <n>
```

`--api-socket`（Herdr 的 JSON API socket，即 `herdr status --json` 中的 `server.socket` 本身）可省略。指定该参数时，如果能获取目标窗格的实际屏幕尺寸（根据 `pane.process_info` 的 `shell_pid` 定位目标 shell 的控制终端并读取），就按实际尺寸观测；省略该参数或未能读到实际尺寸时，按传入的 `--cols`/`--rows` 值观测（此时也不报错，stderr 输出不变）。MuxPod 调用时会对 `--cols` 应用 80 列下限（即使窗格宽度不足 80 列，也避免因观测失败导致屏幕右端的链接丢失）。由于 MuxPod 调用 `hyperlinks` 时始终传入 `--api-socket`（没有省略该参数的调用方式），实际使用中只要读得到目标窗格实际尺寸就会一直优先使用实际尺寸，这个 80 列下限只在读取实际尺寸失败时作为回退生效。获取光标位置（省略子命令）时 MuxPod 也会对 `--cols` 应用同样的 80 列下限，但它不支持 `--api-socket`（始终原样使用传入的 `--cols`/`--rows`）。

- 成功时：向 stdout 输出单行 JSON 并以 exit 0 退出。示例：
  ```json
  {"paneId":"w1:p2","protocolVersion":22,"frameWidth":120,"frameHeight":40,
   "truncated":false,
   "links":[{"url":"https://example.com/","ranges":[[3,10,24],[4,0,5]]}],
   "rowHashes":[[3,"9f1c..."],[4,"03ab..."]]}
  ```
  - `links[].ranges` 为 `[行, 起始列, 结束列]`（从 0 开始，列以显示单元格计、两端均包含）。跨行链接拆分为逐行区间表示，指向同一 URL 的多个区间合并为一个条目。
  - `rowHashes` 是所有非空行的指纹，供 MuxPod 侧与正文行做对应匹配。
  - 输出量超过 `--max-output-bytes`（默认 60000）时，优先装入靠近屏幕下方的行，装不下的行省略其链接并标注 `truncated: true`。
- 失败时：向 stderr 输出 `{"error":"<kind>"}` 并以非零状态退出。kind 在光标位置获取的分类基础上增加 `render_rejected`（因绘制内容不符合预期而拒绝判定时）。
- URL 先剥离控制字符后返回。剥离后为空或超过 2048 字节的 URL 按无效链接处理。
- OSC 8 URL 中途包含控制字符（C0）的链接，仅剔除该链接（JSON 中不输出被剔除的说明），其余链接、行和光标位置照常返回（以 BEL 结尾的链接同理）。若 URL 中途出现非 ST 的 ESC（如终止符缺失的 OSC 8，会把后续转义序列吞进 URL 的情况）、或画面数据结束时仍无 URL 终止符（ST 或 BEL）、以及其它非预期的绘制内容，则仍按整个画面的 `render_rejected` 处理。

### 获取超链接（滚动缓冲区，`scrollback-links` 子命令）

```sh
herdr-caret-helper scrollback-links --api-socket <herdr-json-api-socket> \
  --socket <client-socket-path> --pane <paneId> --protocol <17|20|22> \
  --cols <n> --window <offsetFromBottom> [--window <n> ...（最多 3 个）] \
  --timeout-ms <n> --restore-budget-ms <n> --max-output-bytes <n> \
  --lock-dir <dir>
```

`--api-socket` 是 Herdr 的 JSON API socket（即 `herdr status --json` 的 `server.socket` 本身）。`--window` 以距离屏幕最底行的行数（偏移量）指定要获取的范围（可指定多个），没有对应 `--rows` 的参数。`--cols` 虽是必填参数，但如下所述，实际列数与行数原则上使用从目标窗格读取到的实际尺寸，因此 `--cols` 的值不一定被直接使用（详见下文），也不会像光标位置获取的 `--cols` 那样做下限抬升。

本命令会临时移动目标窗格的滚动位置，之后务必恢复原位。获取期间，在 PC 端观看同一 Herdr 界面的用户也会看到屏幕短暂滚动。

在 protocol 17/20 下，该过程内部使用直接连接窗格的连接方式（与 Herdr 隐藏命令 `herdr terminal attach`、`herdr terminal session control` 使用的连接方式相同）。如果已有客户端通过这些命令直接连接到同一窗格，原连接会被断开且不会自动重连。Herdr 本体的常规操作界面不参与这种连接方式，因此不受影响（已在真机确认）。

在 protocol 17/20 下，连接前会先检查目标窗格刚查询到的 `pane.get` 结果，只有当 `offset_from_bottom == 0` 且 `max_offset_from_bottom > 0`（画面位于最底部，且存在可向上回溯的滚动缓冲区）时才继续后续处理（读取实际列数、连接、滚动）。不满足该条件时，不读列数、不连接、也不滚动，同样以 exit 0 返回 `windows` 为空数组的成功输出（`restore` 分类在没有可回溯滚动缓冲区时归为 `exact`/`failed`，画面不在最底部时归为 `approximate`，详见后文「已知限制」）。

满足条件时，在连接与观测前一次性读取目标窗格的实际列数和行数（根据 `pane.process_info` 的 `shell_pid` 定位目标 shell 的控制终端并读取其实际屏幕尺寸）。读到的尺寸同时用于连接（Hello/Resize）和各 window 绘制内容的观测。之所以让列数匹配实际值，是因为真机验证发现：连接时传入的列数与目标窗格实际列数不同，会直接改写该窗格的实际尺寸并向目标程序发送尺寸变更通知（SIGWINCH）。因此始终以实际尺寸而非 `--cols` 连接和观测。如果读取不到实际尺寸，则不建立连接并以 `winsize_unavailable` 失败（此时也不执行滚动）。在引入这项处理之前的验证中曾观测到一次尺寸变更通知，其最初触发原因尚未查明。像素单位尺寸（字体实际像素大小）不一致的情况尚未验证。

protocol 22 使用 Herdr API（`pane.scroll`）移动和恢复滚动位置，不走上述直接连接，因此实际尺寸读取只与观测各 window 的绘制内容有关（与滚动本身无关）。此观测对实际尺寸读取采用 fail-open：读取成功则使用读到的值（列数和行数均使用），读取失败则使用 `--cols` 传入的值与目标窗格 `pane.get` 中的 `scroll.viewport_rows` 组合。

普通画面的超链接获取（hyperlinks）和光标位置获取的观测，无论指定什么尺寸都不会改变目标窗格的屏幕尺寸（已在真机确认，不受此影响）。

`--lock-dir` 是必填参数，MuxPod 会传入 `${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret/locks/`（权限 0700）。对同一窗格的并发执行通过该目录下按窗格划分的锁文件串行化。锁由操作系统在进程退出时释放，异常退出也不会残留。

- 成功时：向 stdout 输出单行 JSON 并以 exit 0 退出。示例：
  ```json
  {"paneId":"w1:p2","protocolVersion":22,"restore":"exact",
   "windows":[{"requestedOffset":120,"actualOffset":120,
     "frameWidth":120,"frameHeight":40,"truncated":false,
     "links":[{"url":"https://example.com/","ranges":[[3,10,24]]}],
     "rowHashes":[[0,"9f1c..."],[1,"03ab..."]]}]}
  ```
  - `restore` 表示能否恢复原位置的分类：
    - `exact`：原本位于滚动缓冲区最底部，因此精确回到最底部。
    - `approximate`：原本不在最底部，结合获取期间新产生的输出行数回到了近似位置（可能因输出量或 Herdr 端取整而不完全精确一致）。
    - `skipped_reset`：获取期间因用户操作等原因已经回到最底部，因此没有再移动位置。
    - `failed`：恢复调用本身失败或超时。此时移动后的滚动位置会原样保留（在 PC 端手动重新滚动即可复位）。
  - `links`、`rowHashes` 和输出截断打包方式与 `hyperlinks` 相同。
  - `truncated: true` 除了标注因输出上限省略的窗口外，也标注绘制内容被拒绝的窗口（相当于 `render_rejected` 或非全屏绘制的窗口）。被拒绝的窗口 `links` 与 `rowHashes` 为空，但窗口数量和顺序保持不变。此类窗口的 `frameWidth`/`frameHeight`：能读到画面数据时取该帧尺寸；因非全屏绘制无法使用帧数据时取观测所用尺寸（17/20 下，以及 22 下能读到实际行列数时取读到的实际尺寸，22 下读取失败时取 `--cols` 和目标窗格 viewport 行数）。其余窗口的获取和位置恢复照常进行。如果观测到的所有窗口都被拒绝，则执行恢复后将整体以 `render_rejected` 失败返回。连接失败、超时等非绘制拒绝导致的失败，仍按整体失败处理。
  - MuxPod 侧不会把 `truncated: true` 的窗口标记为「已获取」，下次滚动停止时（遵循现有的启动间隔限制）该窗口会重新纳入获取范围。因输出上限未完全装入的窗口同样处理，若内容未变可能会出现重复获取。
- 失败时：在 `hyperlinks` 的失败分类之外，还可能返回 `busy`（对同一窗格的获取与另一进程冲突）、`unsupported_scroll`（protocol 不支持滚动操作）、`attach_rejected`（滚动缓冲区获取连接被拒绝或断开）、`winsize_unavailable`（protocol 17/20 下未能读取目标窗格实际列数）。`winsize_unavailable` 时未建立连接，因此也不执行位置恢复。其它失败即使获取本身失败，也必定尝试恢复位置。

helper 单次执行（整条命令）的耗时参考如下。测量使用 `podman exec`（针对容器的本地执行，不经 SSH）连续调用 20 次，按墙钟计时：

| protocol | 次数 | 最小 | 中位数 | 最大 |
|---|---|---|---|---|
| 17 | 20 | 291ms | 292.0ms | 293ms |
| 20 | 20 | 291ms | 292.0ms | 295ms |
| 22 | 20 | 368ms | 547.5ms | 574ms |

以上数值均包含对容器的 `exec` 启动开销，属于偏保守的上限（不是 helper 纯处理时间）。并且 17/20 与 22 分别在独立容器、不同 pane 历史大小下测量，条件并不完全一致，因此不作为 3 个 protocol 间的严格对比，仅作各自的参考值。

上面是 helper 整条命令的执行时间；「PC 端画面实际处于滚动状态的时间」（从开始移动位置到恢复完成）作为另一项独立指标单独测量（在容器内高频检查窗格位置，测量从位置变化到恢复原位的时间，不含命令启动开销）。分别指定 1 个和 3 个 `--window`（本 helper 支持的最大数量）的结果如下，均在 300ms 以内：

| protocol | 窗口数 | 最小 | 中位数 | 最大 |
|---|---|---|---|---|
| 17 | 1 | 16ms | 17ms | 19ms |
| 20 | 1 | 16ms | 18.5ms | 35ms |
| 22 | 1 | 21ms | 22ms | 24ms |
| 17 | 3 | 26ms | 50.5ms | 69ms |
| 20 | 3 | 51ms | 52ms | 145ms |
| 22 | 3 | 54ms | 56ms | 58ms |

3 窗口耗时约为 1 窗口的 2.5~3 倍，考虑到是串行执行 3 次移动与恢复，增幅合理。protocol 20、3 窗口的最大值 145ms 只在 20 次中出现 1 次，可能是测量用的位置查询调用本身出现短暂延迟（其余 19 次都在 51~70ms 区间），实际恢复完成时间可能早于该最大值。

## 远程部署（由 MuxPod 使用）

部署位置为 content-addressed cache：

```
${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret/<sha256>/herdr-caret-helper
```

- 以临时文件名 SFTP 上传 → 重新校验 `sha256sum`/大小 → rename → `chmod 0700`
- 已存在文件哈希一致时不重复上传

删除方式（由用户显式执行）：

```sh
rm -rf "${XDG_CACHE_HOME:-$HOME/.cache}/mux-pod/herdr-caret"
```

该目录不仅包含部署的 helper 本体，也包含 `scrollback-links` 使用的锁文件（位于 `herdr-caret/locks/` 下），因此上述一条命令即可把两者一并清除。

MuxPod 侧的缓存清理 UI 不在本功能初期范围内。

## 构建与 manifest

分发二进制：`assets/herdr-caret-helper/<platform>/herdr-caret-helper`
manifest：`assets/herdr-caret-helper/manifest.json`（记录 size、sha256）

CI（`.github/workflows/ci.yml` 的 `herdr-caret-helper` job）负责验证 `cargo test`、musl 静态构建，以及 manifest 与已提交 asset 的 size/sha256 一致性。

本地重新构建步骤（工具链固定在 `tools/herdr-caret-helper/rust-toolchain.toml`）：

```sh
cd tools/herdr-caret-helper
rustup target add x86_64-unknown-linux-musl aarch64-unknown-linux-musl

# x86_64（不依赖 glibc 的静态二进制）
cargo build --release --target x86_64-unknown-linux-musl

# aarch64（使用 zig 链接器交叉编译）
cargo install cargo-zigbuild --version 0.22.3 --locked
cargo zigbuild --release --target aarch64-unknown-linux-musl
```

将构建产物同步到 assets 后更新 manifest 中的 size/sha256：

```sh
cd <repo-root>
for id in linux-x86_64 linux-aarch64; do
  f="assets/herdr-caret-helper/$id/herdr-caret-helper"
  echo "$id size=$(stat -c%s "$f") sha256=$(sha256sum "$f" | cut -d' ' -f1)"
done
# 改写 manifest.json 对应字段（可用 python 一并校验）
python3 - <<'EOF'
import hashlib, json, pathlib
m = json.loads(pathlib.Path('assets/herdr-caret-helper/manifest.json').read_text())
for p in m['platforms']:
    d = pathlib.Path(p['asset']).read_bytes()
    assert len(d) == p['size'], p['id']
    assert hashlib.sha256(d).hexdigest() == p['sha256'], p['id']
print('manifest OK')
EOF
```

注意：即使是 Rust 静态二进制，也可能因内嵌路径等环境差异而无法做到字节完全一致。manifest 中的 sha256 表示与「已提交的分发二进制」一致，不保证 CI 重编译的字节可复现性。

## 已知限制

- **仅快照方式**：每次按需新建连接获取 1 帧。同一 socket 上的持续跟踪（push 监听）无法在复现实验中保证，不在范围内（另立 Issue）。
- **`cursor: null` 是正常观测结果**：TUI 应用等隐藏光标的终端会返回 `cursor: null`。这不是失败而是「光标隐藏」状态，MuxPod 侧不绘制光标并保持常规显示。
- **ObserveTerminal 之后发送 Resize**：TerminalObserve 连接若不接入服务器的渲染循环可能收不到首帧，因此发送相同尺寸的 Resize 作为 render kick（对 observe 客户端只会更新客户端侧记录的尺寸，不会 resize 被观测终端本身）。
- **未知 pane 按 timeout 处理**：服务器对 target 解析失败不返回错误消息，因此收不到帧直至超时。失败分类归为 `timeout`（立即回退，无副作用）。
- **frames 上限 16MiB**：超出按 `decode_error` 拒绝。
- **`--cols`/`--rows` 不能指定为 0**：光标位置获取的 `--cols`/`--rows`、`hyperlinks` 的 `--cols`/`--rows`、`scrollback-links` 的 `--cols`（没有 `--rows`）只要指定 0 就会以 `usage_error` 拒绝。
- **滚动缓冲区获取会临时移动画面**：`scrollback-links` 会临时移动目标窗格的滚动位置再恢复。每次获取时，在 PC 端观看同一 Herdr 的用户也会看到屏幕短暂滚动。
- **旧版本下特定客户端可能被断开**：protocol 17/20（Herdr v0.7.5/v0.8.2）下获取滚动缓冲区会使用与 Herdr 隐藏命令 `herdr terminal attach`、`herdr terminal session control` 相同的连接方式直接连接目标窗格。若已有客户端通过这些命令直接连接同一窗格，原连接会被断开且不自动重连。Herdr 本体常规操作界面不参与此连接方式，不受影响（已在真机确认）。
- **滚动位置的移动与恢复不发送输入字节**：protocol 17/20 的移动与恢复只向 Herdr 发送 `AttachScroll`（携带空输入字节的 `PageKey`），helper 自身不直接发送输入字节，这种方式下 Herdr 端也不会向目标程序注入输入字节（已在真机确认。此前使用的旧方式 `Wheel` 在鼠标上报模式下会向目标注入转义序列，现在的 `PageKey` 方式与此不同，不存在注入）。移动只在前文「使用方法」条件（`offset_from_bottom == 0` 且 `max_offset_from_bottom > 0`）满足时执行。向某个 window 发出移动请求后，如果位置与移动前相比未发生变化（protocol 22 除外，不判断是否到达指定位置），则不获取该 window，并直接终止后续所有剩余 window 的获取（不算错误，此前已获取到的 window 原样返回；若位置已移动，即使未到达指定位置也按实际落点位置的内容获取）。恢复只在至少有一个 window 实际移动过位置时才朝最底部方向发送（若一个都没动则不发送恢复命令；但这适用于 17/20 正常成功结束的情况，中途出错或 protocol 22 下只按是否发送过移动请求来决定是否需要恢复）。即使获取期间有新输出产生，恢复也应在最底部停止（源码上已确认 Herdr 端会这样钳制，但尚未在持续输出过程中实测恢复动作本身）。`PageKey` 方式的移动与恢复在真实 shell（bash 5.2.15，通过 `exec bash -i` 启动）上正常工作已在真机确认（zsh 等其它 shell 未确认）。
- **在鼠标上报模式、alternate screen、DECCKM 下移动会被阻止**：目标程序处于以下任一状态时，上述移动无法按要求移动（位置不变）：
  - 鼠标上报模式开启（v0.7.5、v0.8.2 均如此，与是否有 bracketed paste 无关）
  - 处于 alternate screen（v0.7.5、v0.8.2 均如此）
  - DECCKM（应用程序光标键模式）开启（v0.7.5 始终如此，v0.8.2 在没有 bracketed paste 时如此）

  只有在 v0.8.2 且 DECCKM 与 bracketed paste 同时开启时，才不会被阻止、正常移动。处于 alternate screen 时往往没有可回溯的滚动缓冲区（`max_offset_from_bottom == 0`），此时按上述条件根本不会尝试移动。
- **从判定到恢复完成之间与用户操作的竞争**：从紧前一次 `pane.get` 确认 `offset_from_bottom == 0` 到移动、获取、恢复完成之间，如果用户操作了该窗格（如实际滚动操作），其位置会被恢复覆盖。若判定后立即进入被阻止的状态，同样可能丢失原位置。协议中没有将判定到恢复合并为单次原子操作的机制，此限制无法避免（只能通过缩短往返耗时、拉开调用间隔来缓解）。
- **没有输出字段标识是否跳过了获取**：因上述任一原因跳过获取时，输出格式不变。只是该次 window 没有超链接，输出中不包含表示「已跳过」的字段。
- **恢复后位置可能偏移残留（protocol 22）**：protocol 22 即使原显示位置不在最底部也会获取。若获取期间目标窗格有新输出流入，恢复后的位置可能偏移残留（原在最底部时会精确返回原位）。此时输出的 `restore` 变为 `approximate`。
- **因原本不在最底部而未获取时 `restore` 也是 `approximate`（protocol 17/20）**：protocol 17/20 按上述「使用方法」条件，在原本不在最底部时不连接也不滚动（`windows` 为空数组）。虽然此时并未触碰窗格，但输出的 `restore` 没有区分这种情况与 protocol 22 实际偏移的分类，因此同样归为 `approximate`。如果只是因为无可回溯滚动缓冲区（原本就在最底部），则会重新读取原位置并归为 `exact` 或 `failed`。
- **获取期间输入可能使画面跳回最底部**：若用户在获取期间向该窗格输入，显示可能回到最底部，此次获取将无法得到超链接。
- **获取流程在恢复前终止会留下偏移位置**：如果 helper 进程在恢复完成前被强制结束，移动后的滚动位置可能原样残留。MuxPod 通过 SSH 连接不分配 PTY 地以单条命令运行 helper。实测该方式（OpenSSH 10.0p2，默认配置）下，往返途中 SSH 连接断开时，helper 仍会完成恢复流程再退出，未出现位置残留（断开只体现为 helper 最后一次写出失败，此时恢复已完成）。但如果分配 PTY 运行，或 helper 被强制终止（如 SIGKILL、SIGHUP），进程可能在恢复前退出并留下偏移位置。本验证仅在 OpenSSH 上执行，其它 SSH 服务端实现的未确认。若位置残留，在 PC 端将目标窗格手动滚到底即可复位。
- **大量输出时可能匹配不上**：在显示滚动缓冲区期间目标窗格涌入大量输出时，当前显示行与已获取内容的行可能错位不一致，导致无法得到超链接。退出滚动显示再重新进入即可恢复。
- **旧 protocol 不在范围内**：protocol 14/16/19（Herdr v0.7.0~v0.7.4、v0.8.0）早于 MuxPod 支持的最低版本，不在本功能支持范围。
- **绘制方式变化会自动失效**：超链接判定依赖 Herdr 内部绘制处理，不能仅靠 protocol 编号保证。检测到与预期不符的输出时，不返回超链接并回退到常规显示（预期行为）。
- **PC 端宽度变化可能导致链接不出现**：超链接的位置对齐是在获取时按指定宽度（cols）对目标窗格的行生成指纹再比较。获取后 PC 端窗格宽度若立即变化，比对行会不再一致，导致当次获取得不到超链接。退出显示再重新进入即可恢复。
