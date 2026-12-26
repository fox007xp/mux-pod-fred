import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../providers/settings_provider.dart' show settingsProvider;
import '../../../services/backend/domain/wheel_encoder.dart'
    show ScrollSendKind;
import '../../../services/herdr/herdr_commands.dart' show HerdrCommandException;
import 'terminal_input_ports.dart'
    show TerminalInputCapabilities, TerminalInputHost, TerminalPaneSendPort;

/// scrollSend 合并发送状态的唯一所有者（TERM-SCROLL-006~011·C6）。
///
/// 累计刻度、100ms 合并定时器、flush 执行中标志、最近一次观测的
/// 持有 paneMode 和发送方式判定（含测试 override）。I/O 操作
/// 发送经由 [TerminalPaneSendPort]，能力判断经由 [TerminalInputCapabilities]。
/// 模式门控（mode==scrollSend / copy-mode 检测）由调用方负责
/// （[TerminalInputCoordinator]）或 [copyModeDetected] 参数处理。
class TerminalScrollSendController {
  TerminalScrollSendController({
    required this.ref,
    required this.send,
    required this.caps,
    required this.host,
    required bool Function() copyModeDetected,
  }) : _copyModeDetected = copyModeDetected;

  final WidgetRef ref;
  final TerminalPaneSendPort send;
  final TerminalInputCapabilities caps;
  final TerminalInputHost host;
  final bool Function() _copyModeDetected;

  // 带符号的累计刻度（+ = 向上滚动，- = 向下滚动）。
  int _pendingScrollTicks = 0;

  // 100ms 周期的合并 flush 定时器（最多将 8 个刻度拼成 1 条命令·D6）。
  Timer? _scrollSendTimer;

  // flush 执行中标志（防止 await 期间重入）。
  bool _scrollSendFlushInFlight = false;

  // 上次轮询观测到的 paneMode（flush 时确认非 copy-mode·H4②）。
  String _lastPolledPaneMode = '';

  // 测试钩子（C9）：供测试强制指定发送方式，为 null 时按正常规则判断。
  ScrollSendKind? _overrideScrollSendKindForTesting;

  /// 累加刻度（含方向反转、定时器生成，与 HEAD `_onScrollSendTicks`
  /// 一致。mode / copy-mode 门控已由调用方提前判断）。
  void onTicks(int ticks) {
    final settings = ref.read(settingsProvider);
    // C10：方向反转设置开启时反转刻度符号（向上拖动 = 发送向下滚动）。
    final effective = settings.invertScrollSendDirection ? -ticks : ticks;
    _pendingScrollTicks += effective;
    _ensureScrollSendTimer();
  }

  /// 记录最近一次观测到的 paneMode（由轮询调用·H4②）。
  void observePaneMode(String paneMode) {
    _lastPolledPaneMode = paneMode;
  }

  /// 创建合并发送定时器（100ms 周期，仅在未创建时生成·D6）。
  void _ensureScrollSendTimer() {
    if (_scrollSendTimer != null) return;
    _scrollSendTimer = Timer.periodic(
      const Duration(milliseconds: 100),
      (_) => flush(),
    );
  }

  /// 取消合并发送定时器（M4），保留待发送刻度不丢弃。
  void _cancelScrollSendTimer() {
    _scrollSendTimer?.cancel();
    _scrollSendTimer = null;
  }

  /// 丢弃待发送刻度与合并定时器（M4，切换模式/重连/断开时）。
  void discard() {
    _cancelScrollSendTimer();
    _pendingScrollTicks = 0;
  }

  // inventory: TERM-SCROLL-010
  /// 合并发送的 flush 动作（每 100ms 一次·D6）。
  ///
  /// 最多将 8 个刻度拼成一条命令经 [TerminalPaneSendPort] 发出。
  Future<void> flush() async {
    if (host.isDisposed) return;
    if (_pendingScrollTicks == 0 || _scrollSendFlushInFlight) return;

    // H4②：防止 copy-mode 检测（await readPane 后才置位）与 flush 的竞争。
    if (_copyModeDetected() || _lastPolledPaneMode.isNotEmpty) {
      discard();
      return;
    }

    final writer = send.paneWriter;
    final paneId = send.currentPaneId;
    // 断线时直接丢弃（不入队列·R6）。获取不到 writer/paneId 时同样丢弃。
    if (!send.isConnected || writer == null || paneId == null) {
      discard();
      return;
    }

    final up = _pendingScrollTicks > 0;
    final ticks = _pendingScrollTicks.abs().clamp(1, 8);
    // 超出部分（> 8 个刻度）留到下一次 flush 继续发送。
    _pendingScrollTicks = up
        ? (_pendingScrollTicks - ticks)
        : (_pendingScrollTicks + ticks);
    if (_pendingScrollTicks == 0) _cancelScrollSendTimer();

    _scrollSendFlushInFlight = true;
    try {
      await writer.sendScroll(
        paneId,
        kind: resolveKind(),
        up: up,
        ticks: ticks,
      );
      send.boostPolling(); // D6：仅在 flush 时
    } on HerdrCommandException catch (e) {
      // C12：最小监控（A8 环形缓冲区，不发送 SDK）
      send.recordHerdrSwitchEvent('scrollSend flush error (${e.runtimeType})');
    } catch (e) {
      // TmuxCommandException 等失败也记入最小监控（C12）
      send.recordHerdrSwitchEvent('scrollSend flush error (${e.runtimeType})');
    } finally {
      _scrollSendFlushInFlight = false;
    }
  }

  // inventory: TERM-SCROLL-011
  /// 发送方式（[ScrollSendKind]）的判定逻辑（D11·C9）。
  ScrollSendKind resolveKind() {
    final override = _overrideScrollSendKindForTesting;
    if (override != null) return override;
    final setting = ref.read(settingsProvider).scrollSendInput;
    if (setting == 'wheel' && caps.canWheelSend) {
      return ScrollSendKind.wheel;
    }
    return ScrollSendKind.key;
  }

  /// 测试钩子：强制指定发送方式（C9）。传 null 恢复自动判断。
  void setKindOverrideForTesting(ScrollSendKind? kind) {
    _overrideScrollSendKindForTesting = kind;
  }

  /// P5：取消合并定时器（dispose）。
  void dispose() {
    _cancelScrollSendTimer();
  }
}
