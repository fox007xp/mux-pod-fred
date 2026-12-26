import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'category_list_view.dart';
import 'master_detail_view.dart';
import 'settings_breakpoints.dart';

/// 设置页面（入口、按宽度分支）。
///
/// 用 LayoutBuilder 判断宽度，<600dp 走手机列表（push 两层），
/// >=600dp 走平板双 pane。[SettingsBreakpoints.masterDetail] 是分支的唯一来源。
/// 类名不变（被 home_screen.dart:56 / terminal_screen.dart 引用）。
class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= SettingsBreakpoints.masterDetail) {
          return const SettingsMasterDetailView();
        }
        return const SettingsCategoryListView();
      },
    );
  }
}
