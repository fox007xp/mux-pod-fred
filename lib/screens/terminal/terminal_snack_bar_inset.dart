import 'package:flutter/material.dart';

/// 终端页浮动 SnackBar 避让底部键栏的局部主题作用域。
///
/// 终端的特殊键栏与 `LIVE` 直接输入行放在 `Scaffold.body` 末尾（非
/// `bottomNavigationBar`），全局 floating SnackBar 默认只留 10dp 底边距，
/// 会直接盖住底部键区。本组件在 [Scaffold] 外层局部覆盖
/// `snackBarTheme.insetPadding`，把 SnackBar 抬到底部键栏顶边上方 8dp，
/// 同时保留全局 `snackBarTheme` 的其余字段。
///
/// 调用方把底部栏作为 [bottomBar] 传入，并在 [builder] 中把收到的已包装
/// 底部栏放到 `Scaffold.body` 的 Column 末尾即可。尺寸变化通知与测量 key
/// 均由本组件内部挂载，无需调用方配合；自定义键行增删、直接输入开关、
/// SafeArea、未连接横幅导致的高度变化都会自动跟随。
class TerminalSnackBarInsetScope extends StatefulWidget {
  /// 底部键栏内容（特殊键栏或未连接横幅）。
  final Widget bottomBar;

  /// 构建页面内容；把 [builder] 收到的参数放到底部键栏所在的底部槽位。
  final Widget Function(Widget bottomBar) builder;

  const TerminalSnackBarInsetScope({
    super.key,
    required this.bottomBar,
    required this.builder,
  });

  @override
  State<TerminalSnackBarInsetScope> createState() =>
      _TerminalSnackBarInsetScopeState();
}

class _TerminalSnackBarInsetScopeState
    extends State<TerminalSnackBarInsetScope> {
  final GlobalKey _bottomBarKey = GlobalKey();
  final ValueNotifier<double> _bottomHeight = ValueNotifier<double>(0);
  bool _measureScheduled = false;

  @override
  void initState() {
    super.initState();
    _scheduleMeasure();
  }

  @override
  void dispose() {
    _bottomHeight.dispose();
    super.dispose();
  }

  /// 帧后测量底部栏高度（避免在 layout 阶段写 ValueNotifier 触发 setState）。
  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final context = _bottomBarKey.currentContext;
      if (context == null || !context.mounted) return;
      final height = context.size?.height;
      if (height != null && height != _bottomHeight.value) {
        _bottomHeight.value = height;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final measuredBottomBar = SizeChangedLayoutNotifier(
      child: KeyedSubtree(key: _bottomBarKey, child: widget.bottomBar),
    );
    final content = widget.builder(measuredBottomBar);

    return NotificationListener<SizeChangedLayoutNotification>(
      onNotification: (notification) {
        _scheduleMeasure();
        return false;
      },
      child: ValueListenableBuilder<double>(
        valueListenable: _bottomHeight,
        builder: (context, bottomHeight, child) {
          final theme = Theme.of(context);
          // Scaffold 的 floating SnackBar 槽位底锚点已扣除了底部 SafeArea
          // （键盘收起时为 size.height - viewPadding.bottom，键盘弹出时为键盘顶），
          // 而 bottomHeight 包含键栏底部 SafeArea 垫高，故需减去这部分 viewPadding，
          // 使胶囊底在键盘收起与弹出时都精确落在键按钮区上方 8dp。
          final rawBottom =
              bottomHeight + 8 - MediaQuery.viewPaddingOf(context).bottom;
          final bottomInset = rawBottom < 0 ? 0.0 : rawBottom;
          return Theme(
            data: theme.copyWith(
              snackBarTheme: theme.snackBarTheme.copyWith(
                insetPadding: EdgeInsets.fromLTRB(16, 0, 16, bottomInset),
              ),
            ),
            child: child!,
          );
        },
        child: content,
      ),
    );
  }
}
