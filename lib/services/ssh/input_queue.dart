/// 在断开期间把输入排队的类
///
/// 保存 SSH 连接断开期间的按键输入，
/// 以便重连后一次性发送。
class InputQueue {
  final List<String> _queue = [];

  /// 队列最大容量（字符数）
  static const int maxSize = 1000;

  /// 把输入加入队列
  ///
  /// 超过 maxSize 时不加入，isOverflow 变为 true。
  void enqueue(String input) {
    if (length + input.length <= maxSize) {
      _queue.add(input);
    }
  }

  /// 取出队列中所有输入并合并
  ///
  /// 取出后队列清空。
  String flush() {
    if (_queue.isEmpty) return '';
    final result = _queue.join();
    _queue.clear();
    return result;
  }

  /// 清空队列
  void clear() {
    _queue.clear();
  }

  /// 队列是否为空
  bool get isEmpty => _queue.isEmpty;

  /// 队列内总字符数
  int get length {
    int total = 0;
    for (final item in _queue) {
      total += item.length;
    }
    return total;
  }

  /// 是否处于溢出状态（无法再添加）
  bool get isOverflow => length >= maxSize;

  /// 队列中的条目数
  int get itemCount => _queue.length;
}
