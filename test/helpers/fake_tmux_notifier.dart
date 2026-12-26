import 'package:flutter_muxpod/providers/tmux_provider.dart';

/// 覆写 [TmuxNotifier] 返回固定 [TmuxState] 的 stub。
class FakeTmuxNotifier extends TmuxNotifier {
  final TmuxState initialState;

  FakeTmuxNotifier({required this.initialState});

  @override
  TmuxState build() => initialState;
}
