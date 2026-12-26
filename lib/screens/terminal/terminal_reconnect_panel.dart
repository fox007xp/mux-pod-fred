// P4/#125：断线 UX（通信错误面板、重连详情面板）的状态持有者。
//
// 从 root State（terminal_screen.dart）拆出的协作对象。
// 状态更新通过 [markNeedsBuild] 调用父级 setState，MediaQuery 从
// [contextOf] 获取（为把 root 控制在 500 行以内而拆分）。
import 'dart:async';

import 'package:flutter/material.dart';

import 'widgets/reconnect_countdown.dart';

class TerminalReconnectPanel {
  TerminalReconnectPanel({
    required this.markNeedsBuild,
    required this.contextOf,
    required this.isDisposed,
  });

  /// 相当于父 State 的 `setState(() {})`。
  final void Function() markNeedsBuild;

  /// 用于引用 MediaQuery（计算重连面板的箭头位置）。
  final BuildContext Function() contextOf;

  /// 父 State 是否已 dispose。
  final bool Function() isDisposed;

  /// 断线/重连失败的通知抑制标志。首次检测到断线时只显示一次，
  /// 在真正重连成功（isConnected）之前同一个失败不再显示。
  bool _disconnectToastShown = false;

  /// 面板最近一次显示的错误（detail）。面板被用户关掉后，用它判断之后的失败
  /// 是不是新的：错误内容没变（自动重试得到同一个错误）就不再弹，变了才再弹
  /// 一次。
  String? _shownError;

  /// 自动重连等待中的倒计时（剩余秒数，null = 不显示）。
  final countdown = ReconnectCountdown();

  /// 重连中面板（点击倒计时显示打开的详情面板）。
  bool panelVisible = false;
  final indicatorKey = GlobalKey();
  double arrowRight = 100;
  final headerLink = LayerLink();
  Timer? _hideTimer;

  /// 通信错误面板（断线检测、初始连接出错时显示在页面底部）。
  String? title;
  String? body;
  String? detail;
  bool expanded = false;
  Future<void> Function()? onRetry;

  /// "编辑服务器"点击处理（仅认证失败时非 null，null 时面板不显示该动作）。
  VoidCallback? onEditServer;

  /// 显示通信错误面板（断线检测、重连失败）。
  void show({
    required String title,
    required String body,
    required String detail,
    required Future<void> Function() onRetry,
    VoidCallback? onEditServer,
  }) {
    if (isDisposed()) return;

    // 首次显示之后，直到真正重连成功（迁移到 isConnected）之前同一个失败不再显示。
    if (_disconnectToastShown) {
      // 显示期间反映最新的失败。
      if (this.body != null) {
        markNeedsBuild();
        this.title = title;
        this.body = body;
        this.detail = detail;
        this.onRetry = onRetry;
        this.onEditServer = onEditServer;
        _shownError = detail;
        return;
      }
      // 面板被用户关掉后，错误内容没变就不是新的失败，保持关闭。
      if (detail == _shownError) return;
    }
    _disconnectToastShown = true;
    _shownError = detail;

    markNeedsBuild();
    this.title = title;
    this.body = body;
    this.detail = detail;
    expanded = false;
    this.onRetry = onRetry;
    this.onEditServer = onEditServer;
  }

  /// 关闭通信错误面板（点 ×、连接恢复时）。
  void close() {
    if (isDisposed()) return;
    markNeedsBuild();
    body = null;
    detail = null;
    expanded = false;
  }

  /// 真正恢复连接时的重置（解除抑制标志并关闭面板）。
  void onConnectionRestored() {
    _disconnectToastShown = false;
    close();
  }

  /// 同步重连等待中的倒计时（非重连时关闭面板）。
  void sync({
    required bool isReconnecting,
    required bool isWaitingForNetwork,
    DateTime? nextRetryAt,
  }) {
    if (!isReconnecting) {
      _hideTimer?.cancel();
      if (panelVisible) {
        markNeedsBuild();
        panelVisible = false;
      }
    }
    countdown.sync(
      isReconnecting: isReconnecting,
      isWaitingForNetwork: isWaitingForNetwork,
      nextRetryAt: nextRetryAt,
    );
  }

  /// 重连详情面板的开关。打开后 10 秒自动关闭。
  void togglePanel() {
    final box = indicatorKey.currentContext?.findRenderObject() as RenderBox?;
    if (box != null) {
      final center = box.localToGlobal(Offset(box.size.width / 2, 0));
      arrowRight = (MediaQuery.sizeOf(contextOf()).width - 16 - center.dx - 7)
          .clamp(12, 238)
          .toDouble();
    }
    markNeedsBuild();
    panelVisible = !panelVisible;
    _hideTimer?.cancel();
    if (panelVisible) {
      _hideTimer = Timer(const Duration(seconds: 10), () {
        if (!isDisposed() && panelVisible) {
          markNeedsBuild();
          panelVisible = false;
        }
      });
    }
  }

  void toggleExpanded() {
    markNeedsBuild();
    expanded = !expanded;
  }

  void retry() {
    onRetry?.call();
  }

  void dispose() {
    _hideTimer?.cancel();
    countdown.dispose();
  }
}
