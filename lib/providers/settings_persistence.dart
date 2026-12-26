import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/settings_migration.dart';
import 'settings_state.dart';

/// 负责 SharedPreferences 的键/类型映射（读取、保存）与触发数据迁移。
///
/// 键名自早期 `SettingsNotifier` 定义以来保持不变（完全向后兼容）。
/// 值仅为 bool / double / int / String 标量，不做 JSON 序列化。
class SettingsPersistence {
  static const String mobileBackgroundModeKey =
      'settings_mobile_background_mode';
  static const String wifiBackgroundModeKey = 'settings_wifi_background_mode';
  static const String unknownBackgroundModeKey =
      'settings_unknown_background_mode';
  static const String darkModeKey = 'settings_dark_mode';
  static const String themeModeKey = 'settings_theme_mode';
  static const String fontSizeKey = 'settings_font_size';
  static const String fontFamilyKey = 'settings_font_family';
  static const String keepScreenOnKey = 'settings_keep_screen_on';
  static const String screenOrientationKey = 'settings_screen_orientation';
  static const String refreshRateKey = 'settings_refresh_rate';
  static const String scrollbackKey = 'settings_scrollback';
  static const String minFontSizeKey = 'settings_min_font_size';
  static const String zoomFactorKey = 'settings_zoom_factor';
  static const String adjustModeKey = 'settings_adjust_mode';
  static const String directInputEnabledKey = 'settings_direct_input_enabled';
  static const String cjkModeKey = 'settings_cjk_mode';
  static const String keepKeyboardOnEnterKey =
      'settings_keep_keyboard_on_enter';
  static const String showTerminalCursorKey = 'settings_show_terminal_cursor';
  static const String openLinksDirectlyKey = 'settings_open_links_directly';
  // inventory: SETTINGS-HERDR-CARET-005
  static const String experimentalHerdrCaretPositionEnabledKey =
      'settings_experimental_herdr_caret_position_enabled';
  static const String experimentalHerdrHyperlinksEnabledKey =
      'settings_experimental_herdr_hyperlinks_enabled';
  static const String invertPaneNavKey = 'settings_invert_pane_nav';
  // inventory: SETTINGS-SCROLL-SEND-004
  static const String scrollSendInputKey = 'settings_scroll_send_input';
  // inventory: SETTINGS-INVERT-SCROLL-004
  static const String invertScrollSendDirectionKey =
      'settings_invert_scroll_send_direction';
  // inventory: SETTINGS-AUTO-FIT-ZOOM-004
  static const String autoFitZoomOnScrollSendKey =
      'settings_auto_fit_zoom_on_scroll_send';
  static const String languageKey = 'settings_language';
  static const String imageRemotePathKey = 'settings_image_remote_path';
  static const String imageOutputFormatKey = 'settings_image_output_format';
  static const String imageJpegQualityKey = 'settings_image_jpeg_quality';
  static const String imageResizePresetKey = 'settings_image_resize_preset';
  static const String imageMaxWidthKey = 'settings_image_max_width';
  static const String imageMaxHeightKey = 'settings_image_max_height';
  static const String imagePathFormatKey = 'settings_image_path_format';
  static const String imageAutoEnterKey = 'settings_image_auto_enter';
  static const String imageBracketedPasteKey = 'settings_image_bracketed_paste';
  static const String imageSkipConfirmKey = 'settings_image_skip_confirm';
  static const String showKeyOverlayKey = 'settings_show_key_overlay';
  static const String keyOverlayModifierKey = 'settings_key_overlay_modifier';
  static const String keyOverlaySpecialKey = 'settings_key_overlay_special';
  static const String keyOverlayArrowKey = 'settings_key_overlay_arrow';
  static const String keyOverlayShortcutKey = 'settings_key_overlay_shortcut';
  static const String keyOverlayPositionKey = 'settings_key_overlay_position';
  static const String uploadConflictPolicyKey =
      'settings_upload_conflict_policy';
  static const String uploadConcurrencyKey = 'settings_upload_concurrency';
  static const String uploadChunkKbKey = 'settings_upload_chunk_kb';
  // SSH keepalive 全局设置（未设置 = 自动）。
  static const String keepAliveTimeoutKey = 'settings_keep_alive_timeout';

  /// 直接输入的默认值：Android 上默认开，其他平台默认关。
  /// 只在用户从未保存过该设置时生效。
  static bool get defaultDirectInputEnabled =>
      defaultTargetPlatform == TargetPlatform.android;

  /// 从 SharedPreferences 读取全部设置并构造 [AppSettings]。
  ///
  /// 在读取前执行迁移（[SettingsMigrationRunner]）
  /// （调用顺序与原有 `SettingsNotifier._loadSettings` 一致）。
  Future<AppSettings> load() async {
    final prefs = await SharedPreferences.getInstance();
    await SettingsMigrationRunner.run(prefs);

    final legacyDarkMode = prefs.getBool(darkModeKey) ?? true;
    final rawThemeMode = prefs.getString(themeModeKey);
    final themeMode = switch (rawThemeMode) {
      'dark' || 'light' || 'system' => rawThemeMode!,
      _ => legacyDarkMode ? 'dark' : 'light',
    };

    return AppSettings(
      mobileBackgroundMode: BackgroundMode.parse(
        prefs.get(mobileBackgroundModeKey),
        BackgroundMode.connection,
      ),
      wifiBackgroundMode: BackgroundMode.parse(
        prefs.get(wifiBackgroundModeKey),
        BackgroundMode.connection,
      ),
      unknownBackgroundMode: BackgroundMode.parse(
        prefs.get(unknownBackgroundModeKey),
        BackgroundMode.connection,
      ),
      darkMode: themeMode == 'system' ? legacyDarkMode : themeMode == 'dark',
      themeMode: themeMode,
      fontSize: prefs.getDouble(fontSizeKey) ?? 14.0,
      fontFamily: prefs.getString(fontFamilyKey) ?? 'JetBrains Mono',
      keepScreenOn: prefs.getBool(keepScreenOnKey) ?? true,
      screenOrientation: prefs.getString(screenOrientationKey) ?? 'auto',
      refreshRate: prefs.getString(refreshRateKey) ?? 'auto',
      scrollbackLines: prefs.getInt(scrollbackKey) ?? 10000,
      minFontSize: prefs.getDouble(minFontSizeKey) ?? 8.0,
      zoomFactor: prefs.getDouble(zoomFactorKey) ?? 1.0,
      adjustMode: prefs.getString(adjustModeKey) ?? 'autoFit',
      directInputEnabled:
          prefs.getBool(directInputEnabledKey) ?? defaultDirectInputEnabled,
      cjkMode: prefs.getBool(cjkModeKey) ?? false,
      keepKeyboardOnEnter: prefs.getBool(keepKeyboardOnEnterKey) ?? true,
      showTerminalCursor: prefs.getBool(showTerminalCursorKey) ?? true,
      openLinksDirectly: prefs.getBool(openLinksDirectlyKey) ?? false,
      // inventory: SETTINGS-HERDR-CARET-006
      experimentalHerdrCaretPositionEnabled:
          prefs.getBool(experimentalHerdrCaretPositionEnabledKey) ?? false,
      experimentalHerdrHyperlinksEnabled:
          prefs.getBool(experimentalHerdrHyperlinksEnabledKey) ?? false,
      invertPaneNavigation: prefs.getBool(invertPaneNavKey) ?? false,
      // inventory: SETTINGS-SCROLL-SEND-005
      scrollSendInput: prefs.getString(scrollSendInputKey) ?? 'wheel',
      // inventory: SETTINGS-INVERT-SCROLL-005
      invertScrollSendDirection:
          prefs.getBool(invertScrollSendDirectionKey) ?? false,
      // inventory: SETTINGS-AUTO-FIT-ZOOM-005
      autoFitZoomOnScrollSend:
          prefs.getBool(autoFitZoomOnScrollSendKey) ?? false,
      // 历史日语语言值 'ja' 在移除日语支持后迁移为简体中文。
      language: switch (prefs.getString(languageKey)) {
        'ja' => 'zh',
        final String v => v,
        null => 'system',
      },
      showKeyOverlay: prefs.getBool(showKeyOverlayKey) ?? true,
      keyOverlayModifier: prefs.getBool(keyOverlayModifierKey) ?? true,
      keyOverlaySpecial: prefs.getBool(keyOverlaySpecialKey) ?? true,
      keyOverlayArrow: prefs.getBool(keyOverlayArrowKey) ?? true,
      keyOverlayShortcut: prefs.getBool(keyOverlayShortcutKey) ?? true,
      keyOverlayPosition:
          prefs.getString(keyOverlayPositionKey) ?? 'aboveKeyboard',
      imageRemotePath: prefs.getString(imageRemotePathKey) ?? '/tmp/muxpod/',
      imageOutputFormat: prefs.getString(imageOutputFormatKey) ?? 'original',
      imageJpegQuality: prefs.getInt(imageJpegQualityKey) ?? 85,
      imageResizePreset: prefs.getString(imageResizePresetKey) ?? 'original',
      imageMaxWidth: prefs.getInt(imageMaxWidthKey) ?? 1920,
      imageMaxHeight: prefs.getInt(imageMaxHeightKey) ?? 1080,
      imagePathFormat: prefs.getString(imagePathFormatKey) ?? '{path}',
      imageAutoEnter: prefs.getBool(imageAutoEnterKey) ?? false,
      imageBracketedPaste: prefs.getBool(imageBracketedPasteKey) ?? false,
      imageSkipConfirm: prefs.getBool(imageSkipConfirmKey) ?? false,
      uploadConflictPolicy: TransferConflictPolicy.fromPersisted(
        prefs.getString(uploadConflictPolicyKey),
      ),
      uploadConcurrency: prefs.getInt(uploadConcurrencyKey) ?? 2,
      uploadChunkKb: prefs.getInt(uploadChunkKbKey) ?? 256,
      // 非法值（不在预设内或类型不符）回退为 null（自动）。
      keepAliveTimeoutSeconds: AppSettings.keepAliveTimeoutFromPersisted(
        prefs.get(keepAliveTimeoutKey),
      ),
    );
  }

  /// 按值类型保存到 SharedPreferences（仅支持 bool/double/int/String）。
  ///
  /// 传入 null 视为「恢复未设置」并删除该键（例如 keepalive 全局设置
  /// 恢复自动）。现有 setter 均不传 null，因此不受影响。
  Future<void> save(String key, dynamic value) async {
    final prefs = await SharedPreferences.getInstance();
    if (value == null) {
      await prefs.remove(key);
    } else if (value is bool) {
      await prefs.setBool(key, value);
    } else if (value is double) {
      await prefs.setDouble(key, value);
    } else if (value is int) {
      await prefs.setInt(key, value);
    } else if (value is String) {
      await prefs.setString(key, value);
    }
  }
}
