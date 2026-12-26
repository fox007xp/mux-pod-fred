import 'dart:async';

import 'package:flutter/material.dart';

import 'ansi_display_model.dart';

/// 滚动驱动器（持有垂直滚动并提供控制指令、P3-2）。
///
/// - 若外部（父级）传入了 [ScrollController]，只引用、绝不
///   dispose。未指定时内部创建，并在 dispose 时销毁。
/// - 5 种滚动指令（jumpToLineFromTop / scrollToBottom / followToBottom /
///   scrollToTop / scrollToCaret）迁移自原有 `AnsiTextViewState` 的实现。
///   mounted 守卫使用 [AnsiScrollDriverHost.isActive]。
class AnsiScrollDriver {
  /// 滚动计算用的显示模型（行高、已解析行缓存）。
  final AnsiDisplayModel content;

  /// State 侧的宿主（mounted、外部 controller、面板尺寸、已解析光标）。
  final AnsiScrollDriverHost host;

  ScrollController? _internalVerticalScrollController;

  AnsiScrollDriver({required this.content, required this.host});

  /// 仅在未传入外部 controller 时内部创建。
  void attach() {
    if (host.externalVerticalScrollController == null) {
      _internalVerticalScrollController = ScrollController();
    }
  }

  /// 垂直滚动控制器（外部优先）。
  ScrollController get controller =>
      host.externalVerticalScrollController ??
      _internalVerticalScrollController!;

  /// 仅在内部创建时销毁（外部 controller 归父级所有）。
  void dispose() {
    _internalVerticalScrollController?.dispose();
  }

  /// 立即滚动，使指定行索引位于视口最顶部。
  ///
  /// 用于在历史前置插入后，让「原本位于最顶部的行」留在同一位置
  /// （按新增行数做绝对位置移动，不会跳到中间位置）。
  void jumpToLineFromTop(int lineIndex, [int attempt = 0]) {
    if (!host.isActive || !controller.hasClients) return;
    final pos = controller.position;
    final target = lineIndex * content.lineHeight;
    // 内容巨大时，Sliver 在布局到末尾之前 maxScrollExtent 会一直
    // 偏小。先跳到当前最大值推进延迟构建，直到抵达目标，
    // 重复若干帧。
    if (pos.maxScrollExtent + 1.0 < target && attempt < 60) {
      controller.jumpTo(pos.maxScrollExtent);
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => jumpToLineFromTop(lineIndex, attempt + 1),
      );
      return;
    }
    controller.jumpTo(target.clamp(0.0, pos.maxScrollExtent));
  }

  /// 滚动到最底部
  ///
  /// 返回在完成（或中断）时 resolve 的 Future。调用方可据此
  /// 决定程序化滚动期间解除跟随抑制的时机
  /// （已有的 fire-and-forget 调用无需修改即可工作）。
  Future<void> scrollToBottom() {
    final completer = Completer<void>();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!host.isActive || !controller.hasClients) {
        completer.complete();
        return;
      }
      completer.complete(
        controller.animateTo(
          controller.position.maxScrollExtent,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        ),
      );
    });
    return completer.future;
  }

  /// 跟随内容跳到最底部（自动滚动、Issue #87）。
  ///
  /// 不带动画的即时跳转，用于在每次轮询更新时
  /// 校正底部钉住期间的位置偏移。
  ///
  /// 内容生效（ValueNotifier → 重建 → 布局）可能发生在本次调用
  /// 之后，因此在 maxScrollExtent 仍在增长期间
  /// 只重试若干帧（与 [jumpToLineFromTop] 的延迟构建对策同型）。
  void followToBottom([int attempt = 0]) {
    if (!host.isActive || !controller.hasClients) return;
    final pos = controller.position;
    final before = pos.maxScrollExtent;
    if (before > pos.pixels) {
      controller.jumpTo(before);
    }
    if (attempt >= 8) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!host.isActive || !controller.hasClients) return;
      final p = controller.position;
      // 因布局延迟 max 仍在增长，或尚未到达最底部时
      // 继续重试（防止突发输出导致跟随丢失，
      // 上限 6 帧）。
      if (p.maxScrollExtent != before || p.maxScrollExtent > p.pixels) {
        followToBottom(attempt + 1);
      }
    });
  }

  /// 滚动到最顶部
  void scrollToTop() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (controller.hasClients) {
        controller.animateTo(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOut,
        );
      }
    });
  }

  /// 滚动到光标位置
  void scrollToCaret() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!host.isActive) return;
      if (!controller.hasClients) return;

      final parsedLines = content.parsedLinesCache;
      if (parsedLines == null || parsedLines.isEmpty) return;

      // 计算光标行索引（与 build 内逻辑相同）。
      // Phase 4：若给出了 herdr caret 则使用 caret.y（位置未知或
      // 不可见时画面侧不会调用 scrollToCaret，因此这里直接用解析值）。
      final resolvedCaret = host.resolvedCaret;
      final int cursorLineIndex;
      if (parsedLines.length >= host.paneHeight) {
        cursorLineIndex =
            parsedLines.length - host.paneHeight + resolvedCaret.y;
      } else {
        cursorLineIndex = resolvedCaret.y;
      }

      // 光标行的滚动偏移
      final targetOffset = cursorLineIndex * content.lineHeight;

      // 考虑视口高度，使光标行位于中央附近
      final viewportHeight = controller.position.viewportDimension;
      final centeredOffset =
          targetOffset - (viewportHeight / 2) + (content.lineHeight / 2);

      // 钳制到有效范围
      final maxExtent = controller.position.maxScrollExtent;
      final clampedOffset = centeredOffset.clamp(0.0, maxExtent);

      controller.animateTo(
        clampedOffset,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
      );
    });
  }

  /// 当前绘制的行范围（0-based，含两端。
  /// `[i_top, i_bot]`）。
  ///
  /// 利用列表的 `itemExtent` 固定（[AnsiDisplayModel.lineHeight]）这一特点，
  /// 由滚动偏移与视口高度直接算出
  /// （使用与 `scrollToCaret` 相同的 `parsedLinesCache`/`lineHeight`）。
  /// controller 未连接、没有行、lineHeight 非法时返回 `null`
  /// （调用方在下一帧只重试一次）。
  ({int top, int bottom})? visibleLineRange() {
    if (!host.isActive || !controller.hasClients) return null;
    final lines = content.parsedLinesCache;
    if (lines == null || lines.isEmpty) return null;
    final lineHeight = content.lineHeight;
    if (lineHeight <= 0) return null;

    final pos = controller.position;
    final lastIndex = lines.length - 1;
    final top = (pos.pixels / lineHeight).floor().clamp(0, lastIndex);
    final bottomRaw =
        ((pos.pixels + pos.viewportDimension) / lineHeight).ceil() - 1;
    final bottom = bottomRaw.clamp(top, lastIndex);
    return (top: top, bottom: bottom);
  }
}

/// [AnsiScrollDriver] 从 State 读取的宿主接口。
abstract class AnsiScrollDriverHost {
  /// 外部传入的垂直滚动控制器（没有则为 null）。
  ScrollController? get externalVerticalScrollController;

  /// pane 的字符高度（`widget.paneHeight`）。
  int get paneHeight;

  /// 已解析的光标位置（反映 `widget.caret`）。
  ({int x, int y, bool draw}) get resolvedCaret;

  /// State 是否存活（= mounted）。
  bool get isActive;
}
