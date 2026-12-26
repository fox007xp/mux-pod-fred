# T0 测量预研：herdr 0.7.5 mutation 类命令真机基准报告

- 测量时间：2026-08-08T15:14Z（UTC）
- 真机：`mox@192.168.10.132`（Debian 13 / kernel 6.12.57，主机名 `angelic`）
- 被测二进制：`~/.local/bin/herdr` **0.7.5**（`herdr --version`）
- 仓库版本：`feat/support-hardr` @ `0ece3e8`
- 测量方法：通过 SSH 直接执行 herdr CLI，收集响应 JSON 与 `pane read --source recent --raw` 的 `od -c` 输出；转义/控制字符传输通过运行了 `stty -icanon -ixon -ixoff; cat -v` 的测试窗格回显做字节级确认。
- 验证环境：测量当时 `make analyze` / `make test` 均为通过状态（详见自验记录）。
- 原始数据：`tool/herdr-mutation-baseline/results/t0-spike-20260809T000747Z/`

> 注意：本次预研测量中创建的测试 workspace（`t0-spike` / w5）
> 已完成清理。主机已恢复为原有的 4 个 workspace 状态（焦点在 w1）。

---

## ① 全部按键的发送路径分类表（send-keys 接受性实测）

对超过 150 个按键执行 `herdr pane send-keys <PANE> <KEY>`，按返回 `rc=0`（接受）或
`{"error":{"code":"invalid_key","message":"unsupported key <KEY>"}}` + `rc=1`（拒绝）进行分类。

### 1-a. 接受的按键（可通过 send-keys 直接发送，共 21 种）

| 分类 | 接受的按键 |
|---|---|
| 功能键 | F1 F2 F3 F4 F5 F6 F7 F8 F9 F10 F11 F12 |
| 基础键 | Enter Tab Space Backspace BS Escape |
| 方向键 | Up Down Left Right |
| 控制键 | C-c（小写 `c-c` 也接受；`C-x`/`C-a` 等**被拒绝**） |

接受时的实际发送字节（通过 `cat -v` 回显确认）：`F5`→`ESC[15~`、`Up`→`ESC[A`、
`Down`→`ESC[B`、`Left`→`ESC[D`、`Right`→`ESC[C`、`Escape`→ 单独 `ESC`、
`Enter`→`\r`、`Backspace`/`BS`→`0x7f`（DEL）。

### 1-b. 拒绝的按键（不可走 send-keys → **改用 send-text 发送转义/控制字符**）

| 分类 | 拒绝的按键 | 替代发送路径 |
|---|---|---|
| 编辑/移动 | Home End PageUp PageDown Delete Insert（替代拼写 `PgUp PgDn Prior Next Del Ins` `home pageup` 也全部被拒） | `send-text` 转义序列：`ESC[H` `ESC[F` `ESC[5~` `ESC[6~` `ESC[3~` `ESC[2~` |
| C-* 控制键 | C-a C-b C-d C-e C-f C-g C-h C-i C-j C-k C-l C-m C-n C-o C-p C-q C-r C-s C-t C-u C-v C-w C-x C-y C-z（**仅 C-c 被接受**） | `send-text` 控制字符：直接发送 0x01〜0x1a（`C-d`=`0x04`、`C-x`=`0x18` 等） |
| C-* 组合修饰 | C-Space C-Tab C-Enter C-Backspace C-Delete C-Home C-End C-Left C-Right C-Up C-Down C-PageUp C-PageDown C-Insert C-@ C-[ C-\ C-] C-^ C-_ C-? | `send-text` 转义序列：`ESC[1;5A`（C-Up）等 |
| S-*（Shift） | S-Up S-Down S-Left S-Right S-Home S-End S-PageUp S-PageDown S-Delete S-Insert S-Tab S-Space S-Enter S-Backspace S-F1〜S-F12 | `send-text` 转义序列：`ESC[1;2A`（S-Up）等 |
| M-*（Meta） | M-a〜M-z（26 种） M-Up M-Down M-Left M-Right M-Home M-End M-PageUp M-PageDown M-Delete M-Insert M-Tab M-Space M-Enter M-Backspace M-F1〜M-F12 | `send-text` 转义序列：`ESC[1;3C`（M-Right）等，或 ESC+字符 |

**结论**：herdr 0.7.5 的 send-keys 仅支持「F 功能键、基础键、方向键、C-c」这一最小集合。
tmux 具备的 Home/End/PageUp/PageDown/Insert/Delete 以及 S-/M- 修饰组合键全部以
`invalid_key` 拒绝，因此**被拒绝的按键必须走 `send-text` 发送转义序列的路径**。
MuxPod 适配器的按键映射表必须按这两条路径分支处理。

### 1-c. 错误响应格式

```json
{"error":{"code":"invalid_key","message":"unsupported key Home"},"id":"cli:request"}
```
- 被拒绝时 CLI 退出码为 **1**（stdout 输出 JSON-RPC 格式的错误对象）。
- 被接受时 stdout 无输出、退出码为 0。
- 注：误发被接受的按键会直接触发 shell 操作（例如 Enter 执行空行、
  C-c 发送 SIGINT）。所有测量均在空提示符或测试窗格中执行。

---

## ② 转义序列传输确认（send-text 路径）

向正在运行 `stty -icanon -ixon -ixoff; cat -v` 的窗格发送 `herdr pane send-text <PANE> "<字节序列>"`，
再用 `pane read --source recent --raw` 的 `od -c` 做字节级核对。
**所有序列都完整到达应用程序（cat）**。回显为 tty echo 与 cat -v 输出的双重叠加，
因此同一字节序列会出现两次（例如 `\x1b[H` → `^[[H` 出现两次）。

| 逻辑按键 | 发送字节 | cat -v 回显 | 到达 |
|---|---|---|---|
| Home | `\x1b[H` | `^[[H` | ✓ |
| End | `\x1b[F` | `^[[F` | ✓ |
| PageUp | `\x1b[5~` | `^[[5~` | ✓ |
| PageDown | `\x1b[6~` | `^[[6~` | ✓ |
| Delete | `\x1b[3~` | `^[[3~` | ✓ |
| Insert | `\x1b[2~` | `^[[2~` | ✓ |
| F1〜F4 | `\x1bOP` `\x1bOQ` `\x1bOR` `\x1bOS` | `^[OP` 等 | ✓ |
| F5〜F12 | `\x1b[15~` `\x1b[17~` `\x1b[18~` `\x1b[19~` `\x1b[20~` `\x1b[21~` `\x1b[23~` `\x1b[24~` | `^[[15~` 等 | ✓ |
| S-Up/Down/Right/Left | `\x1b[1;2A/B/C/D` | `^[[1;2A` 等 | ✓ |
| S-Home / S-End | `\x1b[1;2H` / `\x1b[1;2F` | `^[[1;2H` 等 | ✓ |
| C-Left/Right/Up/Down | `\x1b[1;5C/D/A/B` | `^[[1;5C` 等 | ✓ |
| C-Home / C-End | `\x1b[1;5H` / `\x1b[1;5F` | `^[[1;5H` 等 | ✓ |
| M-Left/Right/Up/Down | `\x1b[1;3C/D/A/B` | `^[[1;3C` 等 | ✓ |

- `send-text` 直接透传原始字节（不做 bracketed paste 等包装转换）。
- 注意：含转义的序列中有一部分（如 `\x1b[5~` 的 `5~` 部分）视觉上可能按窗格宽度换行，
  但在 `od -c` 输出中已确认作为同一连续字节序列完整到达。

---

## ③ 控制字符传输确认（send-text 路径）

通过 `send-text` 向运行 `stty -icanon -ixon -ixoff; cat -v` 的窗格发送控制字符，
核对 `^X` 形式的回显（`od -c` 输出）。

| 控制字符 | 字节值 | cat -v 回显 | 到达情况 |
|---|---|---|---|
| C-a / C-b / C-e / C-f / C-g / C-h | 0x01 0x02 0x05 0x06 0x07 0x08 | `^A` `^B` `^E` `^F` `^G` `^H` | ✓ |
| **C-d** | **0x04** | `^D` | ✓ |
| **C-x** | **0x18** | `^X` | ✓ |
| C-k / C-l / C-n / C-o / C-p / C-q / C-r / C-s / C-t / C-u / C-v / C-w / C-y | 0x0b 0x0c 0x0e 0x0f 0x10 0x11 0x12 0x13 0x14 0x15 0x16 0x17 0x19 | `^K` 〜 `^Y` | ✓（确认在 -ixon 关闭流控后生效） |
| C-c | 0x03 | —（pty 转换为 SIGINT，终止 cat 进程） | 传输本身成功（被转为信号） |
| C-z | 0x1a | —（pty 转换为 SIGTSTP） | 同上 |

- **C-d/C-x 通过 send-text 作为原始控制字符透传**（若处于 icanon 规范模式，C-d 会作为 EOF
  被终端消费，因此验证必须使用 `stty -icanon`）。
- 注意：即便设置了 `-icanon`，`isig` 仍然生效，因此 C-c(0x03) 与 C-z(0x1a) 会在 pty 层
  被转换为信号，不会以普通字节送达应用。由于 C-c 本身已被 send-keys 接受（见 ①），
  C-c 建议走 send-keys，C-z 则需考虑用转义序列替代或在应用侧抑制处理。
- 在 IXON 流控开启（默认开启）时，C-s(0x13) 会暂停终端输出，因此连续发送控制字符时
  需要加 `-ixon` 关闭流控，或随后用 C-q 恢复输出。

---

## ④ resize 步长换算

`pane resize --direction <dir> --amount <FLOAT>` 实测数据（详细记录见
`results/t0-spike-20260809T000747Z/resize_conversion_notes.md`）。

### 4-a. 基础换算（容器宽 78 字符列，单个左右分屏初始 ratio 0.5）

| `--amount` | 返回 ratio | 目标 pane 宽度 | 列数增减 |
|---|---|---|---|
| 0.05 | 0.55 | 43 | +4 |
| 0.05（第 2 次） | 0.6 | 47 | +4 |
| 0.05（第 3 次） | 0.65 | 51 | +4 |
| 0.1 | 0.75 | 59 | +8 |
| 0.2 | 0.9（达到上限截断） | 70 | +11（被上限截断） |
| 0.5 | 0.9（changed=false） | 70 | +0 |

**列数换算公式**：目标 pane 宽度 = `round(ratio × 容器宽度)`。
→ 在 78 列容器中，**ratio 变化 0.05 ≈ 4 列，0.1 ≈ 8 列，0.2 ≈ 16 列**。

### 4-b. 参数语义（重要）

1. **amount 是叠加到当前 ratio 上的增量**（不是绝对值）：0.5→0.55→0.6→0.75→0.9。
2. **结果会被截断在 [0.1, 0.9] 区间**。达到边界后返回 `changed=false` + `reason:"unchanged"`。
3. **单次调用实际生效的 delta 上限为 0.5**（即使传 amount=0.7 也只按 +0.5 生效）。
4. **负数按绝对值处理**（`-0.4` 等同于 `+0.4`），参数本身不带缩小方向的符号；
   要缩小目标 pane，需朝相反方向调用（即让对侧 pane 增大占比）。
5. `direction` 的含义是「让目标 pane 朝该方向扩张」。若对右侧 pane 指定 `--direction left`，
   反而会减少左侧 pane 的占比（即让右侧 pane 向左扩张）。
6. 响应 JSON 中的 ratio 以浮点数返回（例如 `0.65000004`）。

### 4-c. resize 响应示例（含 layout）

```json
{"id":"cli:pane:resize","result":{"resize":{"changed":true,"focused_pane_id":"w5:p1",
  "layout":{...}, "pane_id":"w5:p1"},"type":"pane_resize"}}
```
- 无变化时：附带 `"reason":"unchanged"`，且 `changed:false`。

---

## ⑤ focus / edges 的实际响应

### 5-a. `pane edges --pane <id>`（相邻方向是否存在 + layout）

```json
{"id":"cli:pane:edges","result":{"edges":{"down":true,"layout":{...},"left":true,
  "pane_id":"w5:p1","right":false,"up":true},"type":"pane_edges"}}
```
- 在横向并排 3 个 pane 的最左侧 pane 上，返回 `right:false`（右侧无相邻 pane）、`left/up/down:true`。
- 支持结构化的方向导航判断（方向 → 是否有相邻 pane）。

### 5-b. `pane focus --direction <dir> --pane <id>`

成功（移动到右侧相邻窗格）：
```json
{"id":"cli:pane:focus","result":{"focus":{"changed":true,"focused_pane_id":"w5:p3",
  "layout":{...},"source_pane_id":"w5:p1"},"type":"pane_focus_direction"}}
```

无相邻窗格（软失败）：
```json
{"id":"cli:pane:focus","result":{"focus":{"changed":false,"focused_pane_id":"w5:p3",
  "layout":{...},"reason":"no_neighbor","source_pane_id":"w5:p1"},"type":"pane_focus_direction"}}
```
- 无相邻窗格时**不报错**，而是返回 `reason:"no_neighbor"` + `changed:false` 的软失败结果，
  CLI 退出码为 0。
- 即使 `changed:false`，`focused_pane_id` 也会返回当前焦点所在的 pane。

---

## ⑥ mutation 响应中 layout JSON 的实际结构

layout JSON 在 `api snapshot` 的 `layouts[]` 以及 resize/zoom/focus/edges 各自响应的
`layout` 字段中结构一致；唯独 split 响应不包含 layout（见下表）。

```json
{
  "area":       {"height":59,"width":78,"x":26,"y":1},
  "focused_pane_id": "w5:p1",
  "panes": [
    {"focused":true,  "pane_id":"w5:p1", "rect":{"height":59,"width":39,"x":26,"y":1}},
    {"focused":false, "pane_id":"w5:p4", "rect":{"height":59,"width":39,"x":65,"y":1}}
  ],
  "splits": [
    {"direction":"right","id":"split_0_root","ratio":0.5,
     "rect":{"height":59,"width":78,"x":26,"y":1}},
    {"direction":"down","id":"split_1_0","ratio":0.6,
     "rect":{"height":59,"width":39,"x":26,"y":1}}
  ],
  "tab_id":"w5:t1", "workspace_id":"w5", "zoomed":false
}
```

| 字段 | 含义 |
|---|---|
| `area` | 整个标签页的显示区域（绝对坐标 x/y + 宽高） |
| `panes[]` | pane 列表，每项含 `focused` / `pane_id` / `rect`（绝对坐标矩形） |
| `splits[]` | 分屏树节点，含 `direction`（right/down）、`id`（`split_0_root` 为根节点）、`ratio`、`rect` |
| `zoomed` | 是否处于放大状态（布尔值）；zoom 开启时为 `true`，但 pane 的 rect 本身不变（见下文） |
| `focused_pane_id` | 该标签页内当前获得焦点的 pane |

### 6-a. 各命令的响应类型（`result.type`）

| 命令 | `result.type` | 是否包含 layout | 备注 |
|---|---|---|---|
| `pane split` | `pane_info` | **不包含**（仅返回新 pane 的 `pane` 对象） | 获取新布局需额外请求 snapshot |
| `pane resize` | `pane_resize` | 包含（`resize.layout`） | `changed` / `pane_id` / `reason`（可选） |
| `pane zoom` | `pane_zoom` | 包含（`zoom.layout`） | `zoom_changed` / `focus_changed` / `zoomed` |
| `pane focus` | `pane_focus_direction` | 包含（`focus.layout`） | `source_pane_id` / `reason`（可选） |
| `pane edges` | `pane_edges` | 包含（`edges.layout`） | `up/down/left/right` 布尔值 |
| `workspace create` | `workspace_created` | — | `workspace` / `tab` / `root_pane` |

### 6-b. zoom 的实际行为（注意事项）

- 执行 `pane zoom --pane <id> --on` 返回：`zoomed:true`、`zoom_changed:true`。
- 但是 **layout JSON 中的 `panes[].rect` 在 zoom 前后保持不变**（实测确认）。
  zoom 状态仅通过 `layouts[].zoomed` 标志表达；快照中的 `panes[]` / `splits[]`
  始终保持**未缩放时的布局尺寸**。
- → 在 MuxPod 中处理 zoom 时，若有按 rect 计算窗格显示大小的实现，需要额外考虑
  `zoomed` 标志（zoom 时画面占满整个标签页，但 rect 仍是未缩放的数值）。

### 6-c. snapshot 整体结构（`api snapshot`）

- `layouts[]`：每个标签页的 layout（结构见上）。`focused_pane_id` 为标签页内的焦点窗格。
- `panes[]`：所有窗格的详细信息（`cwd` / `terminal_id` / `terminal_title` / `revision` /
  `scroll{max_offset_from_bottom,offset_from_bottom,viewport_rows}` / `agent_status` 等）。
- `tabs[]` / `workspaces[]` / `agents[]` / `focused_workspace_id` / `focused_tab_id` /
  `focused_pane_id` / `protocol`(17) / `version`("0.7.5")。

---

## 实测命令汇总（复现步骤）

```bash
# send-keys 接受性（完整按键列表收录在 scripts/remote_sendkeys_sweep.sh）
herdr pane send-keys <PANE> F5            # rc=0（接受）
herdr pane send-keys <PANE> Home          # rc=1 invalid_key（拒绝）

# 被拒绝按键的转义路径（传输确认：cat -v + pane read）
herdr pane send-text <PANE> $'\x1b[H'     # Home
herdr pane send-text <PANE> $'\x1b[5~'    # PageUp
herdr pane send-text <PANE> $'\x04'       # C-d（控制字符）
herdr pane read <PANE> --source recent --raw

# resize / focus / edges / zoom
herdr pane resize --pane <PANE> --direction right --amount 0.1
herdr pane focus  --direction right --pane <PANE>
herdr pane edges  --pane <PANE>
herdr pane zoom   --pane <PANE> --on
herdr api snapshot
```

## 待确认问题（遗留课题）

1. **`pane read --source recent --lines N --raw` 返回空内容**（`--lines` 与 `--raw`
   同时使用时返回 0 字节）；单独使用 `--raw` 或 `--lines` 则正常。需进一步确认 `--lines` 的具体语义。
2. resize 的「单次 delta 最大 0.5」属于基于实测的推断，尚未在源码或文档中交叉印证
   （反汇编二进制时未找到键名映射表，本报告以实测结果为准）。
3. `pane split` 响应不含 layout，因此若要在分屏后立即刷新界面布局，实现上需要额外调用一次
   `api snapshot`（以与现有只读轮询路径保持一致）。
4. C-z（0x1a）经 send-text 发送时会被终端转换为 SIGTSTP。MuxPod 的按键链路需要决定
   是将 C-z 映射为转义序列（如 `\x1b[27;5~`）还是在发送前抑制该组合键。
5. 本次实测以普通 shell（bash）和 `cat -v` 为对象；vim 等全屏 TUI 应用对转义序列的解释
   （例如 `\x1b[H` 是否回到行首光标位置）尚未验证。
