import 'package:flutter/material.dart';

import '../../../l10n/app_localizations.dart';
import '../settings_category.dart';

/// 设置搜索条目描述（仅用于 UI 层，不修改 AppSettings）。
///
/// 所有文案都以函数形式持有，从 [AppLocalizations] 动态解析
/// （A4 约定：不依赖 BuildContext）。搜索索引在 Provider 层构建
/// （无 BuildContext，使用 `l10nForLanguage`），因此
/// 这些函数必须能通过传入 `AppLocalizations` 正常求值。
///
/// - [title] / [description]：条目标题与说明文字（l10n）
/// - [valueLabels]：静态选项的值标签（中英两套解析，当前值由 subtitle 展示）
/// - [groupLabel]：所属分组标题（扁平分类为 null）
/// - [icon]：搜索结果列表显示用（与原 ListTile 的 leading 一致，无图标项为 null）
class SettingsSearchItem {
  const SettingsSearchItem({
    required this.category,
    required this.orderInCategory,
    required this.id,
    required this.title,
    this.description,
    this.valueLabels = const [],
    this.groupLabel,
    this.icon,
  });

  /// 所属分类（排序第二关键字，即 enum 顺序）。
  final SettingsCategory category;

  /// 分类内显示顺序（排序第三关键字，与 sections 排列一致）。
  final int orderInCategory;

  /// 稳定标识键（如 'fontSize'，供后续跳转分类或自动滚动使用）。
  final String id;

  /// 条目标题（l10n）。
  final String Function(AppLocalizations) title;

  /// 说明文字（subtitle · l10n），无说明的项为 null。
  final String? Function(AppLocalizations)? description;

  /// 静态选项的值标签（中英两套解析）。
  final List<String Function(AppLocalizations)> valueLabels;

  /// 所属分组标题（l10n），扁平分类为 null。
  final String? Function(AppLocalizations)? groupLabel;

  /// 搜索结果条目的 leading 图标，与原有 ListTile 的 leading 一致。
  final IconData? icon;
}
