import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../l10n/l10n_lookup.dart';
import 'settings_persistence.dart';
import 'settings_platform_applier.dart';
import 'settings_state.dart';

export 'settings_state.dart';

/// 管理设置的 Notifier
class SettingsNotifier extends Notifier<AppSettings> {
  /// 读写 SharedPreferences（键名、类型映射、触发迁移）。
  final SettingsPersistence _persistence = SettingsPersistence();

  /// 把设置值应用到系统/设备（朝向、刷新率）。
  final SettingsPlatformApplier _applier = SettingsPlatformApplier();

  @override
  AppSettings build() {
    _loadSettings();
    return const AppSettings();
  }

  Future<void> _loadSettings() async {
    final loaded = await _persistence.load();

    // 防止容器销毁后再更新 state（测试中可能在 async 间隙后被销毁）。
    if (!ref.mounted) return;

    state = loaded;

    // 把语言设置写入 l10n 缓存（供没有 BuildContext 的层使用）。
    setCachedLanguage(state.language);

    await _applier.applyOrientation(state.screenOrientation);
    await _applier.applyRefreshRate(state.refreshRate);
  }

  /// 设置深色模式（兼容旧 API：同时同步 themeMode）
  Future<void> setDarkMode(bool value) async {
    await setThemeMode(value ? 'dark' : 'light');
  }

  /// 设置主题模式（'dark' / 'light' / 'system'）。
  /// 处于 'system' 时不改动 [AppSettings.darkMode] 和旧的 bool 键，
  /// 只有选中非 system 时才同步保存两者。
  Future<void> setThemeMode(String value) async {
    final normalized = switch (value) {
      'dark' || 'light' || 'system' => value,
      _ => 'dark',
    };
    final isDark = normalized == 'system'
        ? state.darkMode
        : normalized == 'dark';
    state = state.copyWith(themeMode: normalized, darkMode: isDark);
    await _persistence.save(SettingsPersistence.themeModeKey, normalized);
    if (normalized != 'system') {
      await _persistence.save(SettingsPersistence.darkModeKey, isDark);
    }
  }

  /// 设置字体大小
  Future<void> setFontSize(double value) async {
    state = state.copyWith(fontSize: value);
    await _persistence.save(SettingsPersistence.fontSizeKey, value);
  }

  /// 设置双指缩放倍率（持久化）
  Future<void> setZoomFactor(double value) async {
    state = state.copyWith(zoomFactor: value);
    await _persistence.save(SettingsPersistence.zoomFactorKey, value);
  }

  /// 设置字体族
  Future<void> setFontFamily(String value) async {
    state = state.copyWith(fontFamily: value);
    await _persistence.save(SettingsPersistence.fontFamilyKey, value);
  }

  /// 设置屏幕常亮
  Future<void> setKeepScreenOn(bool value) async {
    state = state.copyWith(keepScreenOn: value);
    await _persistence.save(SettingsPersistence.keepScreenOnKey, value);
  }

  /// 设置屏幕朝向（立即生效）
  Future<void> setScreenOrientation(String value) async {
    state = state.copyWith(screenOrientation: value);
    await _persistence.save(SettingsPersistence.screenOrientationKey, value);
    await _applier.applyOrientation(value);
  }

  /// 设置最大刷新率（立即生效）
  Future<void> setRefreshRate(String value) async {
    state = state.copyWith(refreshRate: value);
    await _persistence.save(SettingsPersistence.refreshRateKey, value);
    await _applier.applyRefreshRate(value);
  }

  /// 设置回滚行数
  Future<void> setScrollbackLines(int value) async {
    state = state.copyWith(scrollbackLines: value);
    await _persistence.save(SettingsPersistence.scrollbackKey, value);
  }

  /// 设置最小字体大小
  Future<void> setMinFontSize(double value) async {
    state = state.copyWith(minFontSize: value);
    await _persistence.save(SettingsPersistence.minFontSizeKey, value);
  }

  /// 设置显示调整模式
  Future<void> setAdjustMode(String value) async {
    state = state.copyWith(adjustMode: value);
    await _persistence.save(SettingsPersistence.adjustModeKey, value);
  }

  /// 设置 DirectInput 模式
  Future<void> setDirectInputEnabled(bool value) async {
    state = state.copyWith(directInputEnabled: value);
    await _persistence.save(SettingsPersistence.directInputEnabledKey, value);
  }

  /// 切换 DirectInput 模式
  Future<void> toggleDirectInput() async {
    await setDirectInputEnabled(!state.directInputEnabled);
  }

  /// 设置 CJK Mode（每次输入法上屏后发送并清空的旧版 DirectInput 行为）
  Future<void> setCjkMode(bool value) async {
    state = state.copyWith(cjkMode: value);
    await _persistence.save(SettingsPersistence.cjkModeKey, value);
  }

  /// 发送 Enter 后保持软键盘打开
  Future<void> setKeepKeyboardOnEnter(bool value) async {
    state = state.copyWith(keepKeyboardOnEnter: value);
    await _persistence.save(SettingsPersistence.keepKeyboardOnEnterKey, value);
  }

  /// 设置终端光标显示
  Future<void> setShowTerminalCursor(bool value) async {
    state = state.copyWith(showTerminalCursor: value);
    await _persistence.save(SettingsPersistence.showTerminalCursorKey, value);
  }

  /// 设置 OSC 8 链接直接打开（默认 false = 弹出确认框）
  Future<void> setOpenLinksDirectly(bool value) async {
    state = state.copyWith(openLinksDirectly: value);
    await _persistence.save(SettingsPersistence.openLinksDirectlyKey, value);
  }

  /// 实验性：设置是否获取 Herdr 光标位置快照
  // inventory: SETTINGS-HERDR-CARET-007
  Future<void> setExperimentalHerdrCaretPositionEnabled(bool value) async {
    state = state.copyWith(experimentalHerdrCaretPositionEnabled: value);
    await _persistence.save(
      SettingsPersistence.experimentalHerdrCaretPositionEnabledKey,
      value,
    );
  }

  /// 实验性：设置是否获取 Herdr 超链接（普通显示与滚动模式共用）
  Future<void> setExperimentalHerdrHyperlinksEnabled(bool value) async {
    state = state.copyWith(experimentalHerdrHyperlinksEnabled: value);
    await _persistence.save(
      SettingsPersistence.experimentalHerdrHyperlinksEnabledKey,
      value,
    );
  }

  /// 设置是否反转 pane 导航方向
  Future<void> setInvertPaneNavigation(bool value) async {
    state = state.copyWith(invertPaneNavigation: value);
    await _persistence.save(SettingsPersistence.invertPaneNavKey, value);
  }

  /// 设置滚动发送方式（'wheel' / 'key'）
  // inventory: SETTINGS-SCROLL-SEND-006
  Future<void> setScrollSendInput(String value) async {
    state = state.copyWith(scrollSendInput: value);
    await _persistence.save(SettingsPersistence.scrollSendInputKey, value);
  }

  /// 设置是否反转滚动发送方向
  // inventory: SETTINGS-INVERT-SCROLL-006
  Future<void> setInvertScrollSendDirection(bool value) async {
    state = state.copyWith(invertScrollSendDirection: value);
    await _persistence.save(
      SettingsPersistence.invertScrollSendDirectionKey,
      value,
    );
  }

  /// 设置滚动发送模式下的自动适配缩放
  // inventory: SETTINGS-AUTO-FIT-ZOOM-006
  Future<void> setAutoFitZoomOnScrollSend(bool value) async {
    state = state.copyWith(autoFitZoomOnScrollSend: value);
    await _persistence.save(
      SettingsPersistence.autoFitZoomOnScrollSendKey,
      value,
    );
  }

  /// 设置显示语言（'system' / 'zh' / 'en'）
  Future<void> setLanguage(String value) async {
    final normalized = value == 'ja' ? 'zh' : value;
    state = state.copyWith(language: normalized);
    setCachedLanguage(normalized);
    await _persistence.save(SettingsPersistence.languageKey, normalized);
  }

  // --- 按键浮层设置的 setter ---
  Future<void> setShowKeyOverlay(bool value) async {
    state = state.copyWith(showKeyOverlay: value);
    await _persistence.save(SettingsPersistence.showKeyOverlayKey, value);
  }

  Future<void> setKeyOverlayModifier(bool value) async {
    state = state.copyWith(keyOverlayModifier: value);
    await _persistence.save(SettingsPersistence.keyOverlayModifierKey, value);
  }

  Future<void> setKeyOverlaySpecial(bool value) async {
    state = state.copyWith(keyOverlaySpecial: value);
    await _persistence.save(SettingsPersistence.keyOverlaySpecialKey, value);
  }

  Future<void> setKeyOverlayArrow(bool value) async {
    state = state.copyWith(keyOverlayArrow: value);
    await _persistence.save(SettingsPersistence.keyOverlayArrowKey, value);
  }

  Future<void> setKeyOverlayShortcut(bool value) async {
    state = state.copyWith(keyOverlayShortcut: value);
    await _persistence.save(SettingsPersistence.keyOverlayShortcutKey, value);
  }

  Future<void> setKeyOverlayPosition(String value) async {
    state = state.copyWith(keyOverlayPosition: value);
    await _persistence.save(SettingsPersistence.keyOverlayPositionKey, value);
  }

  // --- 图片传输设置的 setter ---
  Future<void> setImageRemotePath(String value) async {
    state = state.copyWith(imageRemotePath: value);
    await _persistence.save(SettingsPersistence.imageRemotePathKey, value);
  }

  Future<void> setImageOutputFormat(String value) async {
    state = state.copyWith(imageOutputFormat: value);
    await _persistence.save(SettingsPersistence.imageOutputFormatKey, value);
  }

  Future<void> setImageJpegQuality(int value) async {
    state = state.copyWith(imageJpegQuality: value);
    await _persistence.save(SettingsPersistence.imageJpegQualityKey, value);
  }

  Future<void> setImageResizePreset(String value) async {
    state = state.copyWith(imageResizePreset: value);
    await _persistence.save(SettingsPersistence.imageResizePresetKey, value);
  }

  Future<void> setImageMaxWidth(int value) async {
    state = state.copyWith(imageMaxWidth: value);
    await _persistence.save(SettingsPersistence.imageMaxWidthKey, value);
  }

  Future<void> setImageMaxHeight(int value) async {
    state = state.copyWith(imageMaxHeight: value);
    await _persistence.save(SettingsPersistence.imageMaxHeightKey, value);
  }

  Future<void> setImagePathFormat(String value) async {
    state = state.copyWith(imagePathFormat: value);
    await _persistence.save(SettingsPersistence.imagePathFormatKey, value);
  }

  Future<void> setImageAutoEnter(bool value) async {
    state = state.copyWith(imageAutoEnter: value);
    await _persistence.save(SettingsPersistence.imageAutoEnterKey, value);
  }

  Future<void> setImageBracketedPaste(bool value) async {
    state = state.copyWith(imageBracketedPaste: value);
    await _persistence.save(SettingsPersistence.imageBracketedPasteKey, value);
  }

  /// 传图片前是否跳过确认框
  Future<void> setImageSkipConfirm(bool value) async {
    state = state.copyWith(imageSkipConfirm: value);
    await _persistence.save(SettingsPersistence.imageSkipConfirmKey, value);
  }

  // --- 文件传输设置（#41）的 setter ---
  /// 设置文件名冲突策略
  Future<void> setUploadConflictPolicy(TransferConflictPolicy value) async {
    state = state.copyWith(uploadConflictPolicy: value);
    await _persistence.save(
      SettingsPersistence.uploadConflictPolicyKey,
      value.persistedValue,
    );
  }

  /// 设置并发上传数（限制在 1~8）
  Future<void> setUploadConcurrency(int value) async {
    final clamped = value.clamp(1, 8);
    state = state.copyWith(uploadConcurrency: clamped);
    await _persistence.save(SettingsPersistence.uploadConcurrencyKey, clamped);
  }

  /// 设置上传写入块大小（KB，限制在 16~8192）
  Future<void> setUploadChunkKb(int value) async {
    final clamped = value.clamp(16, 8192);
    state = state.copyWith(uploadChunkKb: clamped);
    await _persistence.save(SettingsPersistence.uploadChunkKbKey, clamped);
  }

  /// 设置 SSH keepalive 探测超时（秒，null = 自动）。
  ///
  /// 传 null 时删除 SharedPreferences 中的键，状态也回到未设置（自动）。
  Future<void> setKeepAliveTimeoutSeconds(int? value) async {
    state = state.copyWith(
      keepAliveTimeoutSeconds: value,
      clearKeepAliveTimeout: value == null,
    );
    await _persistence.save(SettingsPersistence.keepAliveTimeoutKey, value);
  }

  Future<void> setBackgroundMode(
    NetworkKind network,
    BackgroundMode mode,
  ) async {
    final key = switch (network) {
      NetworkKind.mobile => SettingsPersistence.mobileBackgroundModeKey,
      NetworkKind.wifi => SettingsPersistence.wifiBackgroundModeKey,
      NetworkKind.unknown => SettingsPersistence.unknownBackgroundModeKey,
    };
    state = state.copyWith(
      mobileBackgroundMode: network == NetworkKind.mobile ? mode : null,
      wifiBackgroundMode: network == NetworkKind.wifi ? mode : null,
      unknownBackgroundMode: network == NetworkKind.unknown ? mode : null,
    );
    await _persistence.save(key, mode.name);
  }

  /// 重新加载
  Future<void> reload() async {
    await _loadSettings();
  }
}

/// 设置 Provider
final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(() {
  return SettingsNotifier();
});

/// 深色模式 Provider（便捷访问）
final darkModeProvider = Provider<bool>((ref) {
  return ref.watch(settingsProvider).darkMode;
});

/// 滚轮发送（SGR 1006）是否已验证可用。
///
/// Phase 0 实测（tool/tmux-sgr-baseline/ 的 B1/B2 通过，tmux 3.7b / herdr 0.7.5）表明
/// tmux / herdr 两个 backend 都已验证 SGR 可原样透传，因此为 true。
/// 将来 `PaneCapabilities.wheelSend`（lib/services/backend/domain/pane_writer.dart）
/// 若回退为 false，这里的值也要一并改回 false。
/// 设置页据此决定是否显示「未验证」的降级说明。
// inventory: SETTINGS-SCROLL-SEND-007
final wheelSendVerifiedProvider = Provider<bool>((ref) => true);
