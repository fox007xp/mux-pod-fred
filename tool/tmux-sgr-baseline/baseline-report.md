# SGR 透传实测报告（Phase 0：`tool/tmux-sgr-baseline/`）

- 测量时间：2026-08-10T15:07:05Z（UTC）
- 目标提交：`2449c8e`（`feat/scroll-emulation`）
- 运行环境（Open Questions #5）：
  - tmux：**3.7b**
  - herdr：**0.7.5**（可连接服务端）
  - OS：Linux jocho 6.18.35-1-lts x86_64 GNU/Linux
  - Flutter 3.38.6 stable / Dart 3.10.7
  - 详情记录在 `results/20260810T150705Z/metadata.txt`
- 测量方法：`tool/tmux-sgr-baseline/capture_baseline.sh`（B1~B4）。
  **B5（手势竞争）通过 widget 测试与真机确认（不在脚本范围内）**。

## 结果汇总

| 编号 | 项目 | 结果 | 日志 |
|---|---|---|---|
| B1 | tmux `send-keys -l` 直接透传 SGR（`ESC[<64;1;1M`） | **PASS** | `results/20260810T150705Z/b1.log` |
| B2 | herdr `send-text` 透传 SGR / 纯文本（同时兼测 (b) 字符键发送是否经 sendText 透传） | **PASS** | `results/20260810T150705Z/b2.log` |
| B3 | copy-mode 中发送 SGR 的行为（R1：开头的 ESC 是否变成 cancel、剩余字符是否变成垃圾字符） | **OBSERVED** | `results/20260810T150705Z/b3.log` |
| B4 | 拼接发送（8 个 tick 的 SGR 合并为一条命令发送） | **PASS** | `results/20260810T150705Z/b4.log` |

### B1（tmux `send-keys -l` 透传 SGR）— PASS

向接收端 `stty raw -echo; cat`（通过 pipe-pane 记录字节流）用 `send-keys -l` 发送 `ESC[<64;1;1M`，确认接收字节流中**原样包含** `1b 5b 3c 36 34 3b 31 3b 31 4d`（即 `ESC[<64;1;1M`）。tmux 在指定 `-l`（literal）时不会把 SGR 当作键名解析，而是原样透传。

### B2（herdr `send-text` 透传 SGR / 纯文本）— PASS

新建一次性专用 workspace（`sgr-baseline`），在其 pane 中用 `send-text` 启动原始字节接收程序（`stty raw -echo; od -An -tx1`）。用 `send-text` 发送 SGR 和纯文本（`hello-sgr-baseline`），通过 `pane read` 确认 od 输出的 hex（`1b 5b 3c 36 34 ...`）（exit 0、stdout 为空，R7）。**同时确认了 (b) 字符键发送经 sendText 透传**（纯文本到达 pane 并产生回显/hex 输出，L0-a #6）。未向任何真实用户 pane 发送。

### B3（copy-mode 中发送 SGR 的行为，R1 实测）— OBSERVED

在 copy-mode 中（`pane_in_mode=1`）用 `send-keys -l` 发送 SGR 的结果：
- 开头的 ESC 使 copy-mode **退出**（`pane_in_mode: 1 → 0`）
- `send-keys` 本身以 **exit 1（`not in a mode`）中断**，剩余的 `[<64;1;1M` **未送达**接收端（未注入垃圾字符）

在该环境（tmux 3.7b）中未发生 R1 假设的「注入垃圾字符」，但确认了 **ESC 会意外退出 copy-mode 的副作用**。通过 `_isCopyModeDetected` 拦截发送并自动切换到 select 模式（D2）不仅能防垃圾注入，也能防「意外退出 copy-mode」（垃圾注入在其它 tmux 版本中仍可能发生，因此保留防护）。

### B4（拼接发送，8 tick / 1 条命令）— PASS

用一条 `send-keys -l` 命令发送 8 个拼接的 SGR（`ESC[<64;1;1M` × 8），确认接收字节流中**原样包含**全部 8 段字节序列。
→ 支持合并发送方案（D6：100ms / 最多 8 个 tick）的合理性。

## `wheelSend` 开启判定（D11 门禁）

| 后端 | 实测依据 | 判定 | 说明 |
|---|---|---|---|
| tmux | B1：**PASS** | **true（已开启）** | `send-keys -l` 完整透传 SGR |
| herdr | B2：**PASS** | **true（已开启）** | `send-text` 透传 SGR / 纯文本 |

> 开启修改的位置是 `lib/services/backend/domain/tmux_pane_writer.dart` /
> `lib/services/backend/domain/herdr_pane_writer.dart` 中
> `const PaneCapabilities(...)` 的 `wheelSend:` 值（只需改能力常量的一行；
> 回滚只需把该行改回 false）。
> ⚠ 实测结果依赖 **tmux 3.7b / herdr 0.7.5** 环境。若在其它版本中 SGR 透传失效，请按本报告步骤（`capture_baseline.sh`）重新实测，并把对应后端的 `wheelSend` 改回 false（回滚步骤见 Implementation Plan §L5 Operations）。

## 备注

- B5（单指拖动与双指捏合的手势竞争，议题 3）通过手势竞技场 widget 测试（`test/screens/terminal/`）和真机确认（Phase 3 #1/#5）。
- 实测复现步骤记录在 `README.md` 与 `results/20260810T150705Z/` 下的日志中。
- 接收方式：tmux 用 `stty raw -echo; cat` + `pipe-pane` 记录字节流（未采用 `od`，因为 tmux 执行 `new-session` 命令时按键输入无法送达）；herdr 在专用 workspace 的 pane 中用 `send-text` 启动 `od` 并用 `pane read` 确认。
