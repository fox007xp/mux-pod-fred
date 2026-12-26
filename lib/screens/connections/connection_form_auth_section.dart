import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/key_provider.dart';
import '../../theme/design_colors.dart';
import 'connection_form_components.dart';

/// 认证区域的展示（认证方式切换、密码框或密钥下拉选择、
/// 损坏密钥警告提示）。
///
/// 不持有自身状态的纯视图组件，状态与回调均由父组件
/// （即 [ConnectionFormScreen] 的 State）传进来。
/// 保持字段声明顺序与 HEAD 完全一致（TextFormField 索引 0..6 依赖此顺序）
/// 因为既有测试已固定了该行为）。
class ConnectionAuthSection extends StatelessWidget {
  const ConnectionAuthSection({
    super.key,
    required this.keysState,
    required this.isEditing,
    required this.authMethod,
    required this.selectedKeyId,
    required this.obscurePassword,
    required this.passwordController,
    required this.onAuthMethodChanged,
    required this.onObscurePasswordChanged,
    required this.onKeySelected,
    required this.onGenerateKey,
  });

  /// 密钥列表状态（来自 [KeyNotifier]）。
  final KeysState keysState;

  /// 是否为编辑模式（新建连接时密码必填）。
  final bool isEditing;

  /// 当前选中的认证方式（`'password'` 或 `'key'`）。
  final String authMethod;

  /// 当前选中的密钥 ID。
  final String? selectedKeyId;

  /// 是否对密码打码显示。
  final bool obscurePassword;

  final TextEditingController passwordController;

  /// 点击认证方式切换项（向父组件通知选中值）。
  final ValueChanged<String> onAuthMethodChanged;

  /// 点击密码可见性切换按钮。
  final VoidCallback onObscurePasswordChanged;

  /// 选择密钥下拉项（将选中值通知父组件）。
  final ValueChanged<String?> onKeySelected;

  /// "去生成密钥"按钮的点击（一把密钥都没有时显示）。
  final VoidCallback onGenerateKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ConnectionSectionHeader(title: context.l10n.connSectionAuth),
        Container(
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outline.withValues(alpha: 0.2),
            ),
          ),
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              _buildAuthMethodToggle(context),
              const SizedBox(height: 16),
              if (authMethod == 'password')
                _buildPasswordInput(context)
              else
                _buildKeyDropdown(context, keysState),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAuthMethodToggle(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    return Container(
      decoration: BoxDecoration(
        color: colorScheme.onSurface.withValues(alpha: isDark ? 0.1 : 0.05),
        borderRadius: BorderRadius.circular(8),
      ),
      padding: const EdgeInsets.all(4),
      child: Row(
        children: [
          Expanded(
            child: GestureDetector(
              onTap: () => onAuthMethodChanged('password'),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: authMethod == 'password'
                      ? colorScheme.primary
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: authMethod == 'password'
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  context.l10n.connAuthPassword,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: authMethod == 'password'
                        ? colorScheme.onPrimary
                        : mutedColor,
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: GestureDetector(
              onTap: () => onAuthMethodChanged('key'),
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                  color: authMethod == 'key'
                      ? colorScheme.primary
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: authMethod == 'key'
                      ? [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.3),
                            blurRadius: 4,
                            offset: const Offset(0, 2),
                          ),
                        ]
                      : null,
                ),
                child: Text(
                  context.l10n.connAuthPrivateKey,
                  textAlign: TextAlign.center,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: authMethod == 'key'
                        ? colorScheme.onPrimary
                        : mutedColor,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPasswordInput(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    final inputColor = isDark
        ? DesignColors.inputDark
        : DesignColors.inputLight;
    return TextFormField(
      controller: passwordController,
      obscureText: obscurePassword,
      autovalidateMode: AutovalidateMode.onUserInteraction,
      style: GoogleFonts.jetBrainsMono(
        fontSize: 14,
        color: colorScheme.onSurface,
      ),
      decoration: ConnectionInputStyle.borderlessDecoration(
        hintText: context.l10n.connPasswordHint,
        hintStyle: GoogleFonts.jetBrainsMono(color: mutedColor),
        prefixIcon: Icon(Icons.key, color: mutedColor, size: 20),
        suffixIcon: IconButton(
          icon: Icon(
            obscurePassword ? Icons.visibility_off : Icons.visibility,
            color: mutedColor,
            size: 20,
          ),
          onPressed: () => onObscurePasswordChanged(),
        ),
        fillColor: inputColor,
        primaryColor: colorScheme.primary,
        showFocusedBorder: true,
      ),
      validator: (value) {
        if (!isEditing && (value == null || value.isEmpty)) {
          return context.l10n.connPasswordRequired;
        }
        return null;
      },
    );
  }

  Widget _buildKeyDropdown(BuildContext context, KeysState keysState) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    final inputColor = isDark
        ? DesignColors.inputDark
        : DesignColors.inputLight;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          // 选中的密钥已不在列表里（被删除）时按未选择显示，与跳板机下拉的处理一致。
          initialValue: keysState.keys.any((k) => k.id == selectedKeyId)
              ? selectedKeyId
              : null,
          decoration: ConnectionInputStyle.borderlessDecoration(
            fillColor: inputColor,
            prefixIcon: Icon(
              Icons.vpn_key_outlined,
              color: mutedColor,
              size: 20,
            ),
          ),
          dropdownColor: colorScheme.surface,
          style: GoogleFonts.spaceGrotesk(
            fontSize: 14,
            color: colorScheme.onSurface,
          ),
          items: keysState.keys.map((key) {
            final damaged = !key.isAvailable;
            return DropdownMenuItem(
              value: key.id,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(key.name),
                  if (damaged) ...[
                    const SizedBox(width: 6),
                    Icon(
                      Icons.warning_amber,
                      size: 14,
                      color: colorScheme.error,
                    ),
                  ],
                ],
              ),
            );
          }).toList(),
          onChanged: (value) => onKeySelected(value),
          validator: (value) {
            if (authMethod == 'key' && value == null) {
              return context.l10n.connSelectKeyRequired;
            }
            return null;
          },
          hint: Text(
            keysState.keys.isEmpty
                ? context.l10n.connNoKeysAvailable
                : context.l10n.connSelectKey,
            style: GoogleFonts.spaceGrotesk(color: mutedColor),
          ),
        ),
        if (authMethod == 'key' && keysState.keys.isEmpty) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: Text(
                  context.l10n.connNoKeysFoundAddInKeys,
                  style: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    color: colorScheme.error,
                  ),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(
                  visualDensity: VisualDensity.compact,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  textStyle: GoogleFonts.spaceGrotesk(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                onPressed: onGenerateKey,
                child: Text(context.l10n.connGoGenerateKey),
              ),
            ],
          ),
        ],
        if (authMethod == 'key' &&
            selectedKeyId != null &&
            isKeyDamaged(keysState, selectedKeyId)) ...[
          const SizedBox(height: 8),
          _buildDamagedKeyWarning(context),
        ],
      ],
    );
  }

  /// 选中了损坏密钥时显示警告
  Widget _buildDamagedKeyWarning(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        context.l10n.connDamagedKeyWarning,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          fontSize: 12,
          color: colorScheme.onErrorContainer,
        ),
      ),
    );
  }
}
