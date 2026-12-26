// ignore_for_file: deprecated_member_use

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../providers/settings_provider.dart';

/// 表示「自动」的对话框内 sentinel 值（不在预设列表中）。
const int _autoValue = 0;

/// SSH keepalive 探测超时选择对话框（自动 / 5~60 秒）。
///
/// 选择经 `setKeepAliveTimeoutSeconds` 写入 SharedPreferences
/// （settings_keep_alive_timeout）持久化。「自动」对应 null（未设置）。
Future<void> showKeepAliveTimeoutPicker(
  BuildContext context,
  WidgetRef ref,
  int? current,
) async {
  final l10n = context.l10n;
  showDialog(
    context: context,
    builder: (ctx) => SimpleDialog(
      title: Text(l10n.settingsKeepAliveTimeout),
      children: [
        RadioListTile<int>(
          title: Text(l10n.settingsKeepAliveAuto),
          subtitle: Text(l10n.settingsKeepAliveTimeoutDescription),
          value: _autoValue,
          groupValue: current ?? _autoValue,
          onChanged: (v) {
            if (v != null) {
              ref
                  .read(settingsProvider.notifier)
                  .setKeepAliveTimeoutSeconds(null);
            }
            Navigator.pop(ctx);
          },
        ),
        for (final seconds in keepAliveTimeoutPresets)
          RadioListTile<int>(
            title: Text(l10n.settingsKeepAliveSeconds(seconds)),
            value: seconds,
            groupValue: current ?? _autoValue,
            onChanged: (v) {
              if (v != null) {
                ref
                    .read(settingsProvider.notifier)
                    .setKeepAliveTimeoutSeconds(v);
              }
              Navigator.pop(ctx);
            },
          ),
      ],
    ),
  );
}
