import 'package:flutter_riverpod/flutter_riverpod.dart';

/// 管理当前选中连接 ID 的 Notifier
class SelectedConnectionIdNotifier extends Notifier<String?> {
  @override
  String? build() => null;

  void select(String? id) {
    state = id;
  }
}

/// 管理搜索关键词的 Notifier
class ConnectionSearchNotifier extends Notifier<String> {
  @override
  String build() => '';

  void setQuery(String query) {
    state = query;
  }

  void clear() {
    state = '';
  }
}

/// 搜索关键词 Provider
final connectionSearchProvider =
    NotifierProvider<ConnectionSearchNotifier, String>(() {
      return ConnectionSearchNotifier();
    });

/// 排序选项
enum ConnectionSortOption {
  nameAsc,
  nameDesc,
  lastConnectedDesc,
  lastConnectedAsc,
  hostAsc,
  hostDesc,
}

/// 管理排序选项的 Notifier
class ConnectionSortNotifier extends Notifier<ConnectionSortOption> {
  @override
  ConnectionSortOption build() => ConnectionSortOption.lastConnectedDesc;

  void setSort(ConnectionSortOption option) {
    state = option;
  }
}

/// 排序选项 Provider
final connectionSortProvider =
    NotifierProvider<ConnectionSortNotifier, ConnectionSortOption>(() {
      return ConnectionSortNotifier();
    });

/// 当前选中连接 ID 的 Provider
final selectedConnectionIdProvider =
    NotifierProvider<SelectedConnectionIdNotifier, String?>(() {
      return SelectedConnectionIdNotifier();
    });
