import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/app_localizations.dart';

/// 设置页分类，显示顺序即枚举顺序（display → about）。
///
/// labelKey / icon 计划与 P1-C4 新增 ARB 键在同一提交中
/// 加入（FIN-2），此前该枚举仅用于保存状态。
enum SettingsCategory { display, behavior, connection, about }

/// 平板双栏布局中选中的分类状态。
///
/// - 初始值为第一个分类（display）。
/// - 跨 MaterialApp 重建和 tab 切换保持状态，因此不使用 autoDispose。
/// - 测试中可用 overrideWith 覆盖控制。
class SettingsCategoryNotifier extends Notifier<SettingsCategory> {
  @override
  SettingsCategory build() => SettingsCategory.display;

  void select(SettingsCategory category) => state = category;
}

final settingsCategoryProvider =
    NotifierProvider<SettingsCategoryNotifier, SettingsCategory>(
      SettingsCategoryNotifier.new,
    );

/// 分类的显示名与图标（P1-C4 引入，FIN-2）。
extension SettingsCategoryX on SettingsCategory {
  /// 本地化后的分类名称。
  String labelKey(AppLocalizations l10n) => switch (this) {
    SettingsCategory.display => l10n.settingsCategoryDisplay,
    SettingsCategory.behavior => l10n.settingsCategoryBehavior,
    SettingsCategory.connection => l10n.settingsCategoryConnection,
    SettingsCategory.about => l10n.settingsCategoryAbout,
  };

  /// 列表与详情页使用的图标。
  IconData get icon => switch (this) {
    SettingsCategory.display => Icons.palette_outlined,
    SettingsCategory.behavior => Icons.touch_app_outlined,
    SettingsCategory.connection => Icons.sync_alt,
    SettingsCategory.about => Icons.info_outline,
  };
}
