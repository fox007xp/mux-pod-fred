import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../navigation/current_tab_provider.dart';
import '../../../theme/design_colors.dart';
import '../search/settings_search_provider.dart';

/// 设置搜索输入框。
///
/// - autofocus：**关闭**（进入界面时不自动弹出键盘）
/// - 查询词以 [settingsSearchProvider] 为准，与 controller 双向同步
///   （通过 `ref.listen` 同步：搜索条目点击或空状态清除等所有
///   更新 Provider 的路径都会同步到 controller）
/// - 离开设置页（currentTabProvider 切到非 Settings=4）时取消焦点，
///   自动收起软键盘（L2-5 事件表）
class SettingsSearchField extends ConsumerStatefulWidget {
  const SettingsSearchField({super.key});

  @override
  ConsumerState<SettingsSearchField> createState() =>
      _SettingsSearchFieldState();
}

class _SettingsSearchFieldState extends ConsumerState<SettingsSearchField> {
  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode();

  /// HomeScreen 的 tab 顺序：0=Servers，1=Keys，2=Dashboard，3=Notify，4=Settings。
  /// home_screen.dart 不在本模块维护范围（只读），因此常量定义在此处。
  static const int _settingsTabIndex = 4;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: ref.read(settingsSearchProvider));
    // 让 suffix 清除按钮（依赖 controller.text）随键盘输入同步刷新。
    _controller.addListener(_onControllerChanged);
  }

  void _onControllerChanged() {
    setState(() {});
  }

  @override
  void dispose() {
    _controller.removeListener(_onControllerChanged);
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final colorScheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;

    // 以 Provider 为准：外部（搜索结果条目、空状态清除等）引起的
    // 变更同步到 controller。与当前输入同值的更新会被跳过，
    // 所以打字过程中光标位置不会跳动。
    ref.listen(settingsSearchProvider, (prev, query) {
      if (query != _controller.text) {
        _controller.text = query;
      }
    });

    // 离开当前 tab（切到非 Settings tab）时移除输入框焦点。
    ref.listen(currentTabProvider, (prev, next) {
      if (prev == _settingsTabIndex && next != _settingsTabIndex) {
        _focusNode.unfocus();
      }
    });

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: TextField(
        controller: _controller,
        focusNode: _focusNode,
        autofocus: false,
        onChanged: (value) =>
            ref.read(settingsSearchProvider.notifier).setQuery(value),
        style: TextStyle(fontSize: 14, color: colorScheme.onSurface),
        decoration: InputDecoration(
          hintText: l10n.settingsSearchHint,
          hintStyle: TextStyle(
            fontSize: 14,
            color: isDark
                ? DesignColors.textMuted
                : DesignColors.textMutedLight,
          ),
          prefixIcon: Icon(
            Icons.search,
            size: 20,
            color: isDark
                ? DesignColors.textMuted
                : DesignColors.textMutedLight,
          ),
          suffixIcon: _controller.text.isNotEmpty
              ? IconButton(
                  icon: const Icon(Icons.clear, size: 16),
                  tooltip: l10n.settingsClearSearch,
                  onPressed: () {
                    _controller.clear();
                    ref.read(settingsSearchProvider.notifier).clear();
                  },
                  color: isDark
                      ? DesignColors.textMuted
                      : DesignColors.textMutedLight,
                )
              : null,
          filled: true,
          fillColor: isDark ? DesignColors.inputDark : DesignColors.inputLight,
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: colorScheme.primary, width: 1),
          ),
        ),
      ),
    );
  }
}
