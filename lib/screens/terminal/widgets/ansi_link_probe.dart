/// 选择模式下 OSC 8 链接点击检测的辅助（Issue #61、Phase 5 #15、🤝#3）。
///
/// 选择模式下 `SelectionArea` 会吃掉点击，TextSpan recognizer
/// 因此失效。这里用不参与 gesture arena 的原始指针监听器
/// （[AnsiSelectModeTapProbe]）检测点击，由行 widget（#14）
/// 注册到 [AnsiLinkProbeRegistry] 的解析方式拿到命中位置的 url，
/// 再交给与普通路径相同的启动协调器（全模式点击入口）。
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// 行 widget 注册的、供选择模式解析链接点击的对象。
abstract interface class AnsiLinkProbeTarget {
  /// 是否处于可接收解析请求的状态（行 State 的 mounted）。
  bool get isProbeValid;

  /// 点击的 global 位置在本行文本上，且该位置处于链接区间时
  /// 返回其 URL。越界、非链接区间、未解析返回 null（不 throw）。
  String? resolveLinkAt(Offset globalPosition);
}

/// 持有行 widget 的注册，并根据点击的 global 位置解析链接 URL。
///
/// 同步、no-throw、无副作用的纯读取（解析后的协调器委托由
/// 调用方负责）。注册 / 注销由行 widget 的 State 自行完成
/// （initState / dispose、didUpdateWidget）。
class AnsiLinkProbeRegistry {
  final Set<AnsiLinkProbeTarget> _targets = <AnsiLinkProbeTarget>{};

  /// 注册行 widget（忽略同一对象的重复注册）。
  void register(AnsiLinkProbeTarget target) => _targets.add(target);

  /// 注销行 widget。
  void unregister(AnsiLinkProbeTarget target) => _targets.remove(target);

  /// 从包含该 global 位置的行解析链接 URL。
  ///
  /// 没有命中的行、或位置不在链接区间时返回 null
  /// （url 未解析不 throw，直接吞成 null，探针行契约）。
  String? resolveUrl(Offset globalPosition) {
    for (final target in _targets) {
      if (!target.isProbeValid) {
        continue;
      }
      final url = target.resolveLinkAt(globalPosition);
      if (url != null) {
        return url;
      }
    }
    return null;
  }
}

/// 选择模式的点击检测探针（Listener，不参与 gesture arena）。
///
/// 把「移动量小于 [kTouchSlop] 且按下时间小于 [kLongPressTimeout] 的
/// down→up」判定为点击。长按触发的选择开始和拖动选择
/// 不在检测范围内，不干扰 `SelectionArea` 的既有行为
/// （behavior: translucent，不妨碍子组件接收事件）。
///
/// 多指针**只跟踪第一根**（按 pointer id 比对）。排除第二根手指 down
/// 覆盖首指针判定坐标的结构性问题（Zoom 等双指
/// 操作会超过 [kTouchSlop] 而不构成点击，与原来一样不触发）。
class AnsiSelectModeTapProbe extends StatefulWidget {
  const AnsiSelectModeTapProbe({
    super.key,
    required this.onTapUp,
    required this.child,
  });

  /// 判定为点击时的 global 位置回调（前提：同步、no-throw）。
  final void Function(Offset globalPosition) onTapUp;

  final Widget child;

  @override
  State<AnsiSelectModeTapProbe> createState() => _AnsiSelectModeTapProbeState();
}

class _AnsiSelectModeTapProbeState extends State<AnsiSelectModeTapProbe> {
  /// 待判定点击的指针（仅第一根，按 pointer id 比对）。
  int? _activePointerId;
  Offset? _downPosition;
  Duration? _downTimeStamp;

  @override
  Widget build(BuildContext context) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (event) {
        if (_activePointerId != null) {
          // 第二根及之后的手指不纳入判定（不覆盖首指针的坐标）。
          return;
        }
        _activePointerId = event.pointer;
        _downPosition = event.position;
        _downTimeStamp = event.timeStamp;
      },
      onPointerUp: (event) {
        if (event.pointer != _activePointerId) {
          return;
        }
        _activePointerId = null;
        final downPosition = _downPosition;
        final downTimeStamp = _downTimeStamp;
        _downPosition = null;
        _downTimeStamp = null;
        if (downPosition == null || downTimeStamp == null) {
          return;
        }
        // 长按（开始选择）不当作点击（保持原有的选择操作）。
        if (event.timeStamp - downTimeStamp >= kLongPressTimeout) {
          return;
        }
        // 拖动（选择、滚动）不当作点击。
        if ((event.position - downPosition).distance > kTouchSlop) {
          return;
        }
        widget.onTapUp(event.position);
      },
      onPointerCancel: (event) {
        if (event.pointer != _activePointerId) {
          return;
        }
        _activePointerId = null;
        _downPosition = null;
        _downTimeStamp = null;
      },
      child: widget.child,
    );
  }
}
