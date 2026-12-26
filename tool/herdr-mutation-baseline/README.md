# Herdr mutation baseline (T0 spike)

herdr 0.7.5 的 mutation 类命令（`pane send-keys` / `send-text` / `resize` /
`focus` / `edges` / `zoom` / `split`）的真机实测报告。

## 产出物

| 文件 | 内容 |
|---|---|
| `mutation-baseline-report.md` | **正文**。全部按键发送路径分类、转义/控制字符传输、resize 步长换算、focus/edges 响应、layout JSON 结构 |
| `capture_mutation_baseline.sh` | 实测收集 + 本地验证（`make analyze` / `make test`）的编排脚本 |
| `scripts/remote_sendkeys_sweep.sh` | send-keys 受理性扫描（远程执行、TSV 输出） |
| `scripts/remote_transmission_sweep.sh` | 转义序列传输扫描（cat -v 回显、od -c） |
| `scripts/remote_controlchars_sweep.sh` | 控制字符传输扫描（cat -v 回显） |
| `scripts/remote_mutation_sweep.sh` | split/resize/zoom/edges/focus 响应 JSON 收集 |
| `scripts/remote_resize_precise.sh` | resize amount 换算的精确实测 |
| `results/<timestamp>/` | 实测原始数据（TSV / 日志 / 备注） |

## 主要发现（摘要）

1. **send-keys 只支持最小词汇**: 受理的只有 F1-F12、Enter/Tab/Space/Backspace/BS/Escape、
   4 种方向键、C-c 共 21 种。Home/End/PageUp/PageDown/Insert/Delete、全部 S-*、全部 M-*、
   除 C-c 外的全部 C-* 都以 `invalid_key`（rc=1）被拒绝。
2. **被拒绝的键可通过 send-text 的转义/控制字符路径发送**:
   `send-text` 二进制原样透传。`\x1b[H`(Home)、`\x1b[5~`(PgUp)、`\x04`(C-d)、`\x18`(C-x)
   已通过 cat -v 回显确认字节完整到达。
3. **resize 的 amount 是对当前 ratio 的加法**（不是绝对指定）。钳制范围 [0.1, 0.9]、
   单次 delta 最大 0.5、负值按绝对值处理。单元格换算为 `round(ratio × 容器宽度)`。
4. **mutation 响应的 layout**: resize/zoom/focus/edges 带 layout JSON、
   split 不含（`pane_info`）。zoom 只有 `layouts[].zoomed` 标志，
   `panes[].rect` 仍是非 zoom 时的值。

## 复现步骤

```bash
# 1. 把脚本传到真机后测量（假定主机已配置好 SSH）
tool/herdr-mutation-baseline/capture_mutation_baseline.sh mox@192.168.10.132
```

`capture_mutation_baseline.sh` 会 ①在真机上执行各扫描并把原始数据保存到 `results/<timestamp>/`，
②在本地执行 `make analyze` / `make test`。
