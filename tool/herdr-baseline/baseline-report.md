# T0 测量探针: 现有 herdr 路径 baseline 报告

- 测量时间: 2026-08-08（实现任务 T0～T4b 开始前）
- 目标提交: `d20d751`（`feat/support-hardr`）
- 测量方法: 对现有代码做静态路径分析（带行号）＋ 用临时测量测试
  （`test/tmp_baseline_measure_test.dart`，测量后已删除）做实测。
  实测是统计 `FakeSshClient`（`test/helpers/fake_ssh_client.dart`）的
  `execCommands` 日志与 `FakeSshNotifier.reconnectCalls`。
- 验证环境: baseline 时点 `make analyze` / `make test` 全绿
  （analyze: No issues found / test: 774 tests passed）。

## ① 连接时 snapshot 的获取次数与成败

| 路径 | 实测 | 静态分析 |
|---|---|---|
| sessionName 匹配解析 | **1 次**（成功） | `_setupHerdrSession` → `_resolveHerdrPaneId`（terminal_screen.dart L796-836）只执行 1 次 `adapter.snapshot()` |
| initialPaneId/lastPaneId 直接指定 | **0 次** | `_setupHerdrSession` L775-777 中若 `directId != null` 则不读 snapshot，直接采用 pane ID |

实测 JSON:
```json
{
  "t0_1_snapshot_count_at_connect": 1,
  "t0_1_snapshot_success": true,
  "t0_1_pane_read_count_in_window": 6,
  "t0_1_list_panes_count_at_connect": 0,
  "t0_1_tmux_setup_count_at_connect": 0,
  "t0_1b_snapshot_count_with_direct_pane_id": 0
}
```

- 在 600ms 窗口（相当于 `settle:false` 的 pump）内 pane read 执行了 6 次
  = 与轮询间隔 100ms 的默认值一致。
- 连接时 tmux 设置（`tmux -V` / `set-option`）为 0 次
  （被 herdr 的提前 return L569-576 跳过）。

## ② readPane 失败时的 catch 路径（全部异常→`_attemptReconnect` 的实测）

- `_pollPaneContent`（L931-1065）的 `try/catch` **不区分异常种类**，
  捕获全部异常，若 `!currentState.isReconnecting` 则调用 `_attemptReconnect()`
  （L1054-1061）。不存在按类型的分支。
- 实测: 向 readPane 注入 `SshConnectionError('boom')` → 下一次失败轮询时
  `reconnectCalls` 从 0 增加到 1（＝确认 `_attemptReconnect` 被触发）。

```json
{
  "t0_2_reconnect_calls_after_10_polls": 2,
  "t0_2_pane_read_errors_observed": 8,
  "t0_2_ssh_state_is_reconnecting": false,
  "t0_2_ssh_state_connection": "disconnected"
}
```

- 注: 观测到的 reconnect 次数少于 readPane 错误次数，是因为
  (a) 自适应轮询的退避（`AdaptivePollingInterval`:
  无变化 3 次后从 50ms 线性增加，15 次时达到 2000ms 上限）会让
  错误轮询本身被抽稀，
  (b) fake 的 `reconnect()` 会把 state 置为 `disconnected`，
  于是下一次轮询会进入 SSH 断开侧的提前 return 分支。
  真实环境的 `SshNotifier.reconnect` 会设置 `isReconnecting=true` + 指数退避
  （1s×1.5^n），因此只要 readPane 持续失败，重连就会变成
  **带退避反复进行的重连循环**（R1 的依据）。

## ③ herdr 连接期间 `_startTreeRefresh` / `listAllPanes` 会被触发的事实

- 初始连接路径上不会触发（因为 `_connectAndSetup` L569-576 的 herdr 提前 return
  位于 `_startTreeRefresh()`（L727）之前）→ 实测 0 次。
- 但是 **重连成功时 `_onReconnectSuccess`（L493-514）会无条件调用
  `_startTreeRefresh()`（L506）**。另外 **`_resumePolling`（L398-406）也
  无条件调用 `_startTreeRefresh()`（L404）**。两者都没有 backend 分支。
- 实测: 经过生命周期 `paused → resumed` 后 tree refresh timer
  （10 秒周期）启动，`list-panes -a` 执行了 1 次。

```json
{
  "t0_3_list_panes_before_lifecycle": 0,
  "t0_3_list_panes_after_resume_10s": 1,
  "t0_3_tree_refresh_fires_during_herdr": true
}
```

- 这是 herdr 期间触发 tmux CLI 的 bug（计划 L0-b-08 / A7）。
  修复在 T9a 进行（超出本任务 T0～T4b 的范围）。

## ④ 从错误到重连的次数与时间

- 路径: `_pollPaneContent` catch → `_attemptReconnect()`（L1174-1189）
  → `SshNotifier.reconnect()`（ssh_provider.dart L333-381）。
- 退避常量（ssh_provider.dart 实测）:
  - `_baseDelayMs = 1000`（首次 1 秒）
  - `_backoffMultiplier = 1.5`（指数退避）
  - `_maxDelayMs = 60000`（上限 60 秒）
  - `_maxReconnectAttempts = 0`（**无限制重试**）
  - `_onConnectionStateChanged`（L308-327）中检测到断开也会执行 `reconnect()`
- 实测: readPane 错误 1 次突发只调用 1 次 `reconnect()`
  （`isReconnecting` 守卫 + 轮询抽稀抑制了同一窗口内的多次重入）。
- 结果: 只要错误持续，就会带退避无限制地尝试重连。
  服务器未运行（server-down）导致 readPane 持续失败时也走同一路径，
  ＝重连循环的温床（A1 需要引入判定函数的原因）。

## ⑤ L952/L1084 目标分裂的发生频率

- **L952**（`_pollPaneContent`）: 每次轮询都会求值
  `_pollTargetPaneId ?? ref.read(tmuxProvider.notifier).currentTarget`。
  频率 = 轮询间隔（50～2000ms，默认 100ms）。连接后的 600ms 窗口内
  实测求值 6 次。
- **L1084**（`_loadHistoryForScroll`）: 每次进入滚动模式时都会求值
  （从过度滚动检测 L1249-1263 触发深层历史加载时）。
- herdr 路径: `_pollTargetPaneId` 在连接时为非 null，因此右操作数
  （读取 tmux `currentTarget`）**不会触发**。但该表达式在 2 处重复，
  将来若引入 herdr 的切换（替换固定 pane ID），
  就可能出现「只有一处看到新目标」的分裂（A9 / T4b 的依据）。
- tmux 路径: `_pollTargetPaneId` 始终为 null，因此每次都会读取 `currentTarget`。

## 总结（对 T1～T4b 的启示）

| # | 实测事实 | 落地位置 |
|---|---|---|
| ① | snapshot 在连接时 1 次（TTL 缓存能抑制的是连接之外的多次获取） | T4a `HerdrSnapshotCache`（TTL 5s + single-flight） |
| ② | 全部异常→`_attemptReconnect`（无种类分支）。server-down 时也会重连循环 | T2 `isServerDownException` / T7 按种类分支 |
| ③ | herdr 期间 `list-panes -a` 会经生命周期/重连被触发 | T9a（范围外、已申报） |
| ④ | 退避 1s×1.5^n 无限制 → readPane 持续失败时实质变成重连循环 | T2 / T7 |
| ⑤ | L952/L1084 的 `??` 分裂（herdr 下固定取左操作数、tmux 下固定取右操作数） | T4b `_TargetSource` 统一 |

## 附件: 测量测试原始输出（摘要）

```
00:03 +1: T0-1 connect snapshot count + tree refresh absence
00:03 +2: T0-1b direct pane id skips snapshot
00:03 +3: T0-2 readPane failure path: all exceptions -> _attemptReconnect
00:03 +4: T0-3 tree refresh fires during herdr after lifecycle resume
00:04 +4: All tests passed!
```

（测量用测试文件因属于探针已删除。复现步骤记录在上面的
「测量方法」与实测 JSON 中。）
