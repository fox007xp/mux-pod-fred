// inventory: TERM-SRC-000
/// 获取当前展示目标窗格 ID 的抽象接口（A9）。
///
/// tmux 在每次调用时动态委托当前目标（保留 null 透传），herdr 返回固定
/// 窗格 ID，从而消除了原先 `??` 两套目标来源的分裂写法
/// （`_pollTargetPaneId ?? tmuxProvider.currentTarget`）。
///
/// 抽象接口中只包含 `currentPaneId`，不包含 `switchTarget` / `fetchTree`，
/// 因为 tmux 没有「仅应用内切换显示目标」的概念，放进接口会产生
/// 不真实的语义或空操作。切换逻辑保留在界面方法中。
abstract interface class TargetSource {
  /// 当前展示目标的窗格 ID（tmux 中尚未确定时为 null）。
  String? get currentPaneId;
}

// inventory: TERM-SRC-001
/// tmux：每次调用都动态委托给 `TmuxNotifier.currentTarget`。
///
/// 通过动态委托，即使 tmux split/kill 引起索引偏移，目标也不会变化，
/// 保持原有行为（null 透传同样保留）。
class TmuxTargetSource implements TargetSource {
  final String? Function() _readCurrentTarget;

  TmuxTargetSource(this._readCurrentTarget);

  @override
  String? get currentPaneId => _readCurrentTarget();
}
