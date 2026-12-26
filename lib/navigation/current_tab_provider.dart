import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 当前标签页索引 Notifier
/// 标签页顺序: 0=Servers, 1=Keys, 2=Dashboard, 3=Alerts, 4=Settings
///
/// 既不属于 home 外壳、也不属于各标签页画面的中立模块。
/// 完全不 import screens 下的任何文件（防止画面之间互相循环引用）。
class CurrentTabNotifier extends Notifier<int> {
  @override
  int build() => 2; // Dashboard（中央）为默认页

  void setTab(int index) => state = index;
}

final currentTabProvider = NotifierProvider<CurrentTabNotifier, int>(
  CurrentTabNotifier.new,
);
