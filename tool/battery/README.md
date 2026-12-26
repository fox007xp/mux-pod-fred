# 电池负载测量

`measure.py` 测量已连接终端的 CPU 时间、整机 wlan0 流量以及基准服务器的命令数。**仅限模拟器**，并非测量电池消耗量（mAh）。

## 前提条件

- 指定的 ADB serial 必须是 Android Emulator（脚本内也会检查）。
- 已安装 profile APK，并已连接到目标 tmux/herdr pane。
- `muxpod-bench` 容器中运行着 `while true; do date; sleep 1; done`，且多路复用器调用会记录到 `/var/log/bench-cmd.log`。
- 另外记录被测对象的通信设置、实际生效模式、APK 的 SHA-256。
- 测量期间不要操作其他应用、截屏、安装或并行测量。

## 运行示例

```bash
python3 tool/battery/measure.py --serial EMULATOR_SERIAL \
  --out /tmp/battery-tmux-fg --phase foreground --seconds 1800
python3 tool/battery/measure.py --serial EMULATOR_SERIAL \
  --out /tmp/battery-tmux-home --phase home --seconds 1800
python3 tool/battery/measure.py --serial EMULATOR_SERIAL \
  --out /tmp/battery-tmux-off --phase screen-off --seconds 1800
```

输出目录必须指定为尚未创建的目录。测量按设备逐台串行执行。

- `foreground`: 点亮屏幕并把应用切到前台。
- `home`: 回到 HOME。balance 模式包含最初 1 分钟的保持。
- `screen-off`: 关闭屏幕。若后台宽限期已过，测量期间不会再产生新的宽限期。

测量开始时把模拟器设为未充电状态并重置 batterystats。结束或发生异常时重置充电状态。若因强制结束或宿主机故障导致无法收尾，请确认目标 serial 后执行 `adb -s EMULATOR_SERIAL shell dumpsys battery reset`。

## 产物与解读

- `status.json`: 只有 complete 才视为有效测量。
- `samples.csv`: 时间戳、CPU tick、流量、命令累计、屏幕状态、deep idle 状态。若出现非预期的屏幕状态，则该次测量视为失败。
- `threads_start.txt`、`threads_end.txt`: 测量前后的分线程 CPU 信息。
- `summary.json`: 实际测量秒数与差分。CPU 比率为单核比。
- `batterystats.txt`、`power.txt`、`services.txt`: 保持与服务状态。

即使屏幕获取命令为零，也不代表传输与 keep-alive 通信为零。wlan0 是整机流量，不要把其他应用的通信算到本应用头上。停止试验不断开 SSH，而是结合“切到后台后命令数不再增加”与“回到前台后再次增加”两项来判定。

Android 真机的移动网络、长时间 Doze、iOS 以及实际电池消耗量另行验证。

## 反复切到后台

```bash
python3 tool/battery/home_trials.py --serial EMULATOR_SERIAL \
  --out /tmp/battery-home-trials.jsonl --trials 30
```

每次试验先确认前台 10 秒内命令数增加，回到 HOME 后等待 5 秒，再统计后台 15 秒的命令数。若前台命令数没有增加也视为失败，不能把“只是断开了连接”的状态算作“省电成功”。缩短试验可用选项调整时长，但需与标准试验区分记录。
