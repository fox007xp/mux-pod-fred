/// [TerminalModeController.onModeChanged]（herdr OSC 8 超
/// 链接、滚动模式链接读取的模式退出检测）的测试。
///
/// 验证「只要模式变化就通知，是否离开了 select 由调用方
/// （root）判断」这一设计。这里只检查变化通知本身
/// （通知 previous/next、切换到同一模式时不触发）。
library;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:flutter_muxpod/screens/terminal/input/terminal_input_ports.dart';
import 'package:flutter_muxpod/screens/terminal/input/terminal_mode_controller.dart';
import 'package:flutter_muxpod/screens/terminal/widgets/ansi_terminal_model.dart'
    show TerminalMode;
import 'package:flutter_muxpod/services/backend/domain/pane_frame_reader.dart'
    show PaneCaret;

class _FakeScrollbackPort implements TerminalScrollbackPort {
  @override
  bool get canRead => true;
  @override
  String get displayedContent => '';
  @override
  int get displayedPaneWidth => 80;
  @override
  int get displayedPaneHeight => 24;
  @override
  PaneCaret? get displayedCaret => null;
  @override
  int get scrollbackLimit => 10000;
  @override
  Object? captureTargetIdentity() => null;
  @override
  Future<String?> readScrollbackContent() async => null;
  @override
  void setDisplayedContent(String content) {}
}

class _FakeValidator implements TerminalTargetIdentityValidator {
  @override
  bool isCurrent(Object? identity) => true;
}

typedef _ModeChangeEvent = ({TerminalMode previous, TerminalMode next});

/// 获取构造 [TerminalModeController] 所需的真实 [WidgetRef]（`ref` 仅在
/// 缩放类 getter 中使用，本测试关注的模式切换不会用到它）。
Future<WidgetRef> _pumpRef(WidgetTester tester) async {
  late WidgetRef captured;
  await tester.pumpWidget(
    ProviderScope(
      child: Consumer(
        builder: (context, ref, _) {
          captured = ref;
          return const SizedBox();
        },
      ),
    ),
  );
  return captured;
}

void main() {
  testWidgets('onModeChanged 在模式变化时通知 previous 与 next', (tester) async {
    final controller = TerminalModeController(
      ref: await _pumpRef(tester),
      scrollback: _FakeScrollbackPort(),
      validator: _FakeValidator(),
    );
    final events = <_ModeChangeEvent>[];
    controller.onModeChanged = (previous, next) =>
        events.add((previous: previous, next: next));

    controller.applySelectManual();

    expect(events, hasLength(1));
    expect(events.single.previous, TerminalMode.normal);
    expect(events.single.next, TerminalMode.select);

    controller.applyNormal();

    expect(events, hasLength(2));
    expect(events.last.previous, TerminalMode.select);
    expect(events.last.next, TerminalMode.normal);
  });

  testWidgets('onModeChanged 在切换到相同模式时不触发', (tester) async {
    final controller = TerminalModeController(
      ref: await _pumpRef(tester),
      scrollback: _FakeScrollbackPort(),
      validator: _FakeValidator(),
    );
    final events = <_ModeChangeEvent>[];
    controller.onModeChanged = (previous, next) =>
        events.add((previous: previous, next: next));

    // 初始状态已经是 TerminalMode.normal，因此 normal → normal 不算变化。
    controller.applyNormal();

    expect(events, isEmpty);
  });
}
