# SGR 原样透传实证基线（B1〜B4）

`capture_baseline.sh` 把滚动发送模式（`PaneCapabilities.wheelSend`
翻转、D11 门控）所依赖的 SGR 原样透传、copy-mode 行为、连续发送
记录到带时间戳的目录中。不修改源码与测试文件。

```bash
tool/tmux-sgr-baseline/capture_baseline.sh
```

生成的结果目录:

- `metadata.txt`: commit、工作区状态、OS、tmux/herdr 版本、
  Flutter/Dart 版本（固定执行环境、对应 Open Questions #5）。
- `b1-receiver.out` / `b4-receiver.out` / `b3-receiver.out`: 接收侧
  `od -An -tx1` 收到的字节序列。
- `b1.log` / `b2.log` / `b3.log` / `b4.log`: 各项实测的细节（期望值 vs 接收值）。
- `result.summary`: `B<n>_RESULT=PASS|FAIL|SKIPPED|OBSERVED` 的汇总。

## 实测项目

| # | 内容 | 判定 | 对 wheelSend 的影响 |
|---|------|------|-------------------|
| B1 | 通过 tmux `send-keys -l` 的 SGR（`ESC[<64;1;1M`）原样透传 | 接收字节序列完全一致则 PASS | 启用 tmux 侧 wheel |
| B2 | 通过 herdr `send-text` 的 SGR / 纯文本原样透传（**兼作 (b) 字符键发送的 sendText 原样透传确认**、L0-a #6） | send-text 以 exit 0 且 stdout 为空则 PASS | 启用 herdr 侧 wheel |
| B3 | copy-mode 中的 SGR 发送行为（开头 ESC 是否变成 cancel、其余是否变成垃圾、R1 的实证） | 作为观测事实（OBSERVED）记录 | —（用于确认 `_isCopyModeDetected` 方式是否妥当的资料） |
| B4 | 连续发送（用 1 条命令发送 8 个 tick 的 SGR） | 接收字节序列与 8 段连续内容一致则 PASS | 确认合并方式（D6、最多 8 个 tick）是否妥当 |

**B5（单指拖拽与双指捏合的竞争）不在脚本范围内**（Flutter 的
gesture arena 无法在 shell 中实测。需用 widget 测试 / 真机确认、Phase 0 #4）。

## SKIPPED（未实施）的处理

当 tmux / herdr 不存在或无法连接 herdr 服务器时，把该项
记录为 **SKIPPED（未实施）** 并以 exit 0 结束（因为依赖环境）。
`wheelSend` 翻转只对**实测 PASS 的 backend** 置为 true（D11 门控）。
未实施或未达标的 backend 保持 false（回退到 key）。

## 显式指定输出目录

```bash
tool/tmux-sgr-baseline/capture_baseline.sh /tmp/tmux-sgr-baseline
```

为防止覆盖，指定已存在的目录时会以 73 失败。
