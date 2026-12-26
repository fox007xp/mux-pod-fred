import 'package:flutter/foundation.dart';

/// 软修饰键（CTRL/ALT/SHIFT）按下状态的唯一持有者。
///
/// 作为 ChangeNotifier 通知状态变化。具有消费（逐个通知）和
/// 批量重置（一次通知）两种语义：
/// - [toggle*]：点按钮时按下/解除。
/// - [consumeAll]：发送时消费（按 S→C→M 顺序读取，全部清除）。
/// - [clearAll]：批量重置（仅在有按下时通知一次）。
class SpecialKeysModifierState extends ChangeNotifier {
  bool _shiftPressed = false;
  bool _ctrlPressed = false;
  bool _altPressed = false;

  bool get shift => _shiftPressed;
  bool get ctrl => _ctrlPressed;
  bool get alt => _altPressed;

  /// 是否有修饰键处于按下状态。
  bool get any => _shiftPressed || _ctrlPressed || _altPressed;

  void toggleShift() {
    _shiftPressed = !_shiftPressed;
    notifyListeners();
  }

  void toggleCtrl() {
    _ctrlPressed = !_ctrlPressed;
    notifyListeners();
  }

  void toggleAlt() {
    _altPressed = !_altPressed;
    notifyListeners();
  }

  /// 按消费顺序 S→C→M 读取按下的修饰键，并全部清除。
  ///
  /// 返回值是已消费修饰键的符号列表（例如 `['S', 'C']`）。
  /// 没有按下时返回空列表且不通知（与现有的条件式 setState 相同）。
  List<String> consumeAll() {
    final consumed = <String>[];
    if (_shiftPressed) {
      _shiftPressed = false;
      consumed.add('S');
    }
    if (_ctrlPressed) {
      _ctrlPressed = false;
      consumed.add('C');
    }
    if (_altPressed) {
      _altPressed = false;
      consumed.add('M');
    }
    if (consumed.isNotEmpty) notifyListeners();
    return consumed;
  }

  /// 批量重置（仅在有按下时通知一次）。
  void clearAll() {
    if (!any) return;
    _shiftPressed = false;
    _ctrlPressed = false;
    _altPressed = false;
    notifyListeners();
  }

  /// 只消费 CTRL（Samsung workaround：按要发送的字符分别
  /// 消费 CTRL/ALT 的路径）。只有原本处于按下时才通知并返回 true。
  bool consumeCtrl() {
    if (!_ctrlPressed) return false;
    _ctrlPressed = false;
    notifyListeners();
    return true;
  }

  /// 只消费 ALT（Samsung workaround 路径）。只有原本处于按下时
  /// 才通知并返回 true。
  bool consumeAlt() {
    if (!_altPressed) return false;
    _altPressed = false;
    notifyListeners();
    return true;
  }
}
