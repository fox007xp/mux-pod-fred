import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../l10n/l10n_ext.dart';
import '../theme/design_colors.dart';
import 'special_keys_bar_buttons.dart';
import 'special_keys_bar_tool_buttons.dart';
import 'special_keys_direct_input_engine.dart';
import 'special_keys_modifier_state.dart';
import 'special_keys_token_view.dart';

/// 行布局的计算结果。
class RowLayout {
  const RowLayout({required this.visibleRows, required this.pencilHost});

  /// 应用模式相关的跳过规则后的可见 token 列表（行数与 widget.rows 一致）。
  final List<List<String>> visibleRows;

  /// 首个非空行中放置铅笔（管理）按钮的行索引。
  /// 没有非空行时为 -1（此时单独绘制只含铅笔按钮的占位行）。
  final int pencilHost;
}

/// 行布局决策（传统行判定 `listEquals`、铅笔按钮所在行判定、可见行计算）。
/// 纯函数实现，可独立编写单元测试。
class SpecialKeysBarLayout {
  SpecialKeysBarLayout._();

  /// 计算可见行与铅笔按钮所在行。判定仅依据行内容，不依赖行号
  /// （从原有 build 中逐字原样提取的判定逻辑）。
  static RowLayout compute(
    List<List<String>> rows, {
    required bool directInputEnabled,
    required bool hasImage,
  }) {
    // Rows render exactly the tokens they hold, subject to mode skips.
    final visibleRows = [
      for (final row in rows)
        SpecialKeysTokenView.visibleOf(
          row,
          directInputEnabled: directInputEnabled,
          hasImage: hasImage,
        ),
    ];

    // The manage (pencil) button is pinned to the end of the first row that
    // renders anything — the top row is the custom row, so it lands next to
    // the user's own buttons. When no row renders (every row empty, or no rows
    // at all) a pencil-only strip keeps the editor reachable.
    final pencilHost = visibleRows.indexWhere((row) => row.isNotEmpty);

    return RowLayout(visibleRows: visibleRows, pencilHost: pencilHost);
  }
}

/// 第一行的传统布局（ESC 至减号键，按需附带铅笔按钮）。仅用于默认布局。
class LegacyModifierRow extends StatelessWidget {
  const LegacyModifierRow({
    super.key,
    required this.withManageButton,
    required this.modifiers,
    required this.onManage,
    required this.onInterrupt,
    required this.hapticFeedback,
    required this.sendSpecialKey,
    required this.sendLiteralKey,
  });

  final bool withManageButton;
  final SpecialKeysModifierState modifiers;
  final VoidCallback? onManage;
  final VoidCallback onInterrupt;
  final bool hapticFeedback;
  final void Function(String tmuxKey) sendSpecialKey;
  final void Function(String key) sendLiteralKey;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      color: isDark ? DesignColors.surfaceDark : DesignColors.surfaceLight,
      // Plain Row on purpose: these builders return Expanded, so they share the
      // width. Wrapping this in a horizontal scroll view makes the row
      // unbounded and every flex child an error — the backspace key is just a
      // tenth flex child, and they all get slightly narrower.
      child: Row(
        children: [
          SpecialKeyButton(
            label: 'ESC',
            onTap: () => sendSpecialKey('Escape'),
            hapticFeedback: hapticFeedback,
          ),
          SpecialKeyButton(
            label: 'TAB',
            onTap: () => sendSpecialKey('Tab'),
            hapticFeedback: hapticFeedback,
          ),
          ModifierButton(
            label: 'CTRL',
            isPressed: modifiers.ctrl,
            onPressed: modifiers.toggleCtrl,
            hapticFeedback: hapticFeedback,
          ),
          SpecialKeyButton(
            label: '^C',
            onTap: onInterrupt,
            hapticFeedback: hapticFeedback,
          ),
          ModifierButton(
            label: 'ALT',
            isPressed: modifiers.alt,
            onPressed: modifiers.toggleAlt,
            hapticFeedback: hapticFeedback,
          ),
          ModifierButton(
            label: 'SHIFT',
            isPressed: modifiers.shift,
            onPressed: modifiers.toggleShift,
            hapticFeedback: hapticFeedback,
          ),
          EnterKeyButton(
            onTap: () => sendSpecialKey('Enter'),
            hapticFeedback: hapticFeedback,
          ),
          ShiftEnterKeyButton(
            onTap: () => sendSpecialKey('S-Enter'),
            hapticFeedback: hapticFeedback,
          ),
          LiteralKeyButton(
            label: '/',
            onTap: () => sendLiteralKey('/'),
            hapticFeedback: hapticFeedback,
          ),
          LiteralKeyButton(
            label: '-',
            onTap: () => sendLiteralKey('-'),
            hapticFeedback: hapticFeedback,
          ),
          SpecialKeyButton(
            label: '\u232b',
            onTap: () => sendSpecialKey('BSpace'),
            hapticFeedback: hapticFeedback,
          ),
          if (withManageButton)
            ManageButton(onTap: onManage, hapticFeedback: hapticFeedback),
        ],
      ),
    );
  }
}

/// 第二行的传统布局（导航键 + 数字/Input 键）。仅用于默认布局。
class LegacyNavigationRow extends StatelessWidget {
  const LegacyNavigationRow({
    super.key,
    required this.directInputEnabled,
    required this.onImagePickRequested,
    required this.onDirectInputToggle,
    required this.onInputTap,
    required this.hapticFeedback,
    required this.sendSpecialKey,
    required this.sendLiteralKey,
  });

  final bool directInputEnabled;
  final VoidCallback? onImagePickRequested;
  final VoidCallback? onDirectInputToggle;
  final VoidCallback? onInputTap;
  final bool hapticFeedback;
  final void Function(String tmuxKey) sendSpecialKey;
  final void Function(String key) sendLiteralKey;

  @override
  Widget build(BuildContext context) {
    if (directInputEnabled) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
          child: Row(
            children: [
              ..._buildNavigationControls(),
              const SizedBox(width: 8),
              _buildNumberKeyButton('1'),
              const SizedBox(width: 2),
              _buildNumberKeyButton('2'),
              const SizedBox(width: 2),
              _buildNumberKeyButton('3'),
              const SizedBox(width: 2),
              _buildNumberKeyButton('4'),
            ],
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Row(
        children: [
          ..._buildNavigationControls(),
          const SizedBox(width: 4),
          Expanded(child: CmdInputButton(onTap: onInputTap)),
        ],
      ),
    );
  }

  List<Widget> _buildNavigationControls() {
    return [
      NavigationKeyButton(
        label: 'PgUp',
        onTap: () => sendSpecialKey('PPage'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 2),
      NavigationKeyButton(
        label: 'PgDn',
        onTap: () => sendSpecialKey('NPage'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 2),
      ArrowKeyButton(
        icon: Icons.arrow_left,
        onTap: () => sendSpecialKey('Left'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 2),
      ArrowKeyButton(
        icon: Icons.arrow_drop_up,
        onTap: () => sendSpecialKey('Up'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 2),
      ArrowKeyButton(
        icon: Icons.arrow_drop_down,
        onTap: () => sendSpecialKey('Down'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 2),
      ArrowKeyButton(
        icon: Icons.arrow_right,
        onTap: () => sendSpecialKey('Right'),
        hapticFeedback: hapticFeedback,
      ),
      const SizedBox(width: 8),
      if (onImagePickRequested != null) ...[
        SpecialKeysImageButton(
          onTap: onImagePickRequested,
          hapticFeedback: hapticFeedback,
        ),
        const SizedBox(width: 2),
      ],
      DirectInputToggleButton(
        isEnabled: directInputEnabled,
        onTap: onDirectInputToggle,
        hapticFeedback: hapticFeedback,
      ),
    ];
  }

  /// 数字键按钮（开启 DirectInput 时显示在方向键行中）
  Widget _buildNumberKeyButton(String label) {
    return NumberKeyButton(
      label: label,
      onTap: () => sendLiteralKey(label),
      hapticFeedback: hapticFeedback,
    );
  }
}

/// 通用横向滚动行：按顺序绘制行内 token，如有需要可将
/// 铅笔按钮固定在滚动区域之外。
class GenericTokenRow extends StatelessWidget {
  const GenericTokenRow({
    super.key,
    required this.tokens,
    required this.height,
    required this.showManageButton,
    required this.onManage,
    required this.hapticFeedback,
    required this.tokenView,
    this.scrollController,
  });

  final List<String> tokens;
  final double height;
  final ScrollController? scrollController;
  final bool showManageButton;
  final VoidCallback? onManage;
  final bool hapticFeedback;
  final SpecialKeysTokenView tokenView;

  @override
  Widget build(BuildContext context) {
    if (tokens.isEmpty && !showManageButton) {
      return const SizedBox.shrink();
    }
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      color: isDark ? DesignColors.surfaceDark : DesignColors.surfaceLight,
      child: Row(
        children: [
          if (tokens.isNotEmpty)
            Expanded(
              child: SingleChildScrollView(
                controller: scrollController,
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final token in tokens) ...[
                      tokenView.build(context, token, height: height),
                      const SizedBox(width: 2),
                    ],
                  ],
                ),
              ),
            )
          else
            const Spacer(),
          if (showManageButton)
            ManageButton(onTap: onManage, hapticFeedback: hapticFeedback),
        ],
      ),
    );
  }
}

/// DirectInput 专用输入行（仅含输入框）。回车与退格使用系统键盘自带按键。
///
/// 从引擎接入 controller / focusNode / handleSubmitted / handleHardwareKeyEvent
/// （设计文档 v2-4）。TextField 内嵌在本行中，
/// 保持 `find.byType(TextField)` 能直接找到该输入框的结构。
class DirectInputRow extends StatelessWidget {
  const DirectInputRow({super.key, required this.engine});

  final SpecialKeysDirectInputEngine engine;

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      child: Focus(
        onKeyEvent: engine.handleHardwareKeyEvent,
        child: Container(
          height: 40,
          decoration: BoxDecoration(
            color: DesignColors.success.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: DesignColors.success.withValues(alpha: 0.4),
            ),
          ),
          child: Row(
            children: [
              // LIVE 状态指示器（放在左侧）
              Container(
                margin: const EdgeInsets.only(left: 8),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                  color: DesignColors.success.withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(
                        color: DesignColors.success,
                        shape: BoxShape.circle,
                        boxShadow: [
                          BoxShadow(
                            color: DesignColors.success.withValues(alpha: 0.5),
                            blurRadius: 4,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      'LIVE',
                      style: GoogleFonts.jetBrainsMono(
                        fontSize: 9,
                        fontWeight: FontWeight.w700,
                        color: isDark
                            ? DesignColors.success
                            : DesignColors.successTextLight,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // 输入框
              Expanded(
                child: TextField(
                  controller: engine.controller,
                  focusNode: engine.focusNode,
                  autofocus: true,
                  textInputAction: TextInputAction.send,
                  // 由于输入需透传给终端，禁用操作系统的自动文本改写
                  // （防止 iOS 自动纠正把 ".." 改成 "‥"、Smart Dashes / Smart Quotes 智能替换，
                  // 以及拼写检查触发提前确认）。
                  // ※ 注意不要设置 `enableSuggestions: false`：
                  // 否则 Android 输入法插件（TextInputPlugin.inputTypeFromTextInputType）
                  // 会给 inputType 附加 TYPE_TEXT_VARIATION_VISIBLE_PASSWORD，
                  // 导致无法使用 IME 组合输入（无法通过输入法转换文字）。
                  autocorrect: false,
                  smartDashesType: SmartDashesType.disabled,
                  smartQuotesType: SmartQuotesType.disabled,
                  onSubmitted: engine.handleSubmitted,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 14,
                    color: isDark ? Colors.white : Colors.black87,
                  ),
                  decoration: InputDecoration(
                    hintText: context.l10n.keyBarTypeHere,
                    hintStyle: GoogleFonts.jetBrainsMono(
                      fontSize: 14,
                      color: DesignColors.success.withValues(alpha: 0.5),
                    ),
                    border: InputBorder.none,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 10,
                    ),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
