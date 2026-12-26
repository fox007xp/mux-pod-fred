import 'package:flutter/widgets.dart';

/// 持有各行水平 ScrollController，同步行数变化并滚动到新按钮位置
/// 自动滚动调度（postFrame + isActive 守卫）的负责方。
///
/// ScrollController 按行数创建与销毁。isActive
/// 接收根组件 State 的 `() => mounted`，在执行 postFrame 时
/// 用于检查组件是否仍存活（等同于现有的 `mounted` 守卫）。
class SpecialKeysRowScrollers {
  SpecialKeysRowScrollers({required bool Function() isActive})
    : _isActive = isActive;

  final bool Function() _isActive;

  /// 每行独立的水平滚动控制（新增按钮时自动滚动到该按钮位置）。
  /// 行数是动态的，因此根据行数变化创建与销毁控制器。
  final List<ScrollController> _controllers = [];

  /// 按行数调整 ScrollController 数量（多余的销毁）。
  void sync(int rowCount) {
    while (_controllers.length < rowCount) {
      _controllers.add(ScrollController());
    }
    while (_controllers.length > rowCount) {
      _controllers.removeLast().dispose();
    }
  }

  ScrollController controllerAt(int row) => _controllers[row];

  /// 新增按键是否插入在该行开头（插入到开头则为 true）
  static bool grewAtStart(List<String> before, List<String> after) {
    if (before.isEmpty) return false;
    return after.first != before.first;
  }

  /// 将该行的水平滚动位置移到新按钮所在处
  void scheduleScrollToNewToken(int row, {required bool atStart}) {
    final controller = _controllers[row];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_isActive() || !controller.hasClients) return;
      final position = controller.position;
      if (position.maxScrollExtent > 0) {
        controller.animateTo(
          atStart ? 0 : position.maxScrollExtent,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
  }
}
