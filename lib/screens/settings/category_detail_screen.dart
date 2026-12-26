import 'package:flutter/material.dart';

import '../../l10n/l10n_ext.dart';
import 'categories/settings_category_body.dart';
import 'settings_category.dart';
import 'widgets/settings_app_bar_title.dart';

/// 手机端设置分类详情页（由 root Navigator push 打开）。
///
/// 内容复用与 [SettingsCategoryBody] 相同的组件
/// （响应式差异仅在于并排展示还是 push 新页面）。
/// 底部导航会被覆盖（🤝A3，与现有自定义按键 / 许可证页一致）。
///
/// [initialItemId]：从搜索结果进入时要定位的设置项（`SettingsSearchItem.id`）。
/// 传入时在首帧之后滚动到该项（带 `ValueKey(id)` 的 widget）可见的位置。
/// 因条件显示而不在树里的项（如 JPEG 质量）不做任何处理。
class SettingsCategoryDetailScreen extends StatefulWidget {
  final SettingsCategory category;

  /// 首次显示时滚动到可见位置的设置项 id（从分类列表进入时为 null）。
  final String? initialItemId;

  const SettingsCategoryDetailScreen({
    super.key,
    required this.category,
    this.initialItemId,
  });

  @override
  State<SettingsCategoryDetailScreen> createState() =>
      _SettingsCategoryDetailScreenState();
}

class _SettingsCategoryDetailScreenState
    extends State<SettingsCategoryDetailScreen> {
  @override
  void initState() {
    super.initState();
    final itemId = widget.initialItemId;
    if (itemId != null) {
      // 布局完成后才有可用的位置，所以放到首帧之后执行
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) revealSettingsItem(context, itemId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(
        title: SettingsAppBarTitle(text: widget.category.labelKey(l10n)),
      ),
      body: SettingsCategoryBody(category: widget.category),
    );
  }
}

/// 树里有 [itemId] 对应的项就滚动到可见，没有则不做任何处理。
///
/// 手机详情页和宽屏双栏布局的右侧分类共用：[root] 是要查找的那个分类的内容。
void revealSettingsItem(BuildContext root, String itemId) {
  final target = _findDescendantByKey(root, ValueKey(itemId));
  if (target == null) return;
  Scrollable.ensureVisible(target);
}

/// 在 [root] 的后代里找带 [key] 的 Element（深度优先，取第一个）。
Element? _findDescendantByKey(BuildContext root, Key key) {
  Element? found;
  void visit(Element element) {
    if (found != null) return;
    if (element.widget.key == key) {
      found = element;
      return;
    }
    element.visitChildElements(visit);
  }

  root.visitChildElements(visit);
  return found;
}
