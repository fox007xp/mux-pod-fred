import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/providers/settings_persistence.dart';
import 'package:flutter_muxpod/providers/settings_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  group('SettingsPersistence 键兼容性', () {
    test('键名字符串与原有定义完全兼容', () {
      // 测试里直接写死键名字符串来验证，因此在此固定兼容契约。
      expect(SettingsPersistence.darkModeKey, 'settings_dark_mode');
      expect(SettingsPersistence.themeModeKey, 'settings_theme_mode');
      expect(SettingsPersistence.fontSizeKey, 'settings_font_size');
      expect(SettingsPersistence.fontFamilyKey, 'settings_font_family');
      expect(SettingsPersistence.keepScreenOnKey, 'settings_keep_screen_on');
      expect(
        SettingsPersistence.screenOrientationKey,
        'settings_screen_orientation',
      );
      expect(SettingsPersistence.refreshRateKey, 'settings_refresh_rate');
      expect(SettingsPersistence.scrollbackKey, 'settings_scrollback');
      expect(SettingsPersistence.minFontSizeKey, 'settings_min_font_size');
      expect(SettingsPersistence.zoomFactorKey, 'settings_zoom_factor');
      expect(SettingsPersistence.adjustModeKey, 'settings_adjust_mode');
      expect(
        SettingsPersistence.directInputEnabledKey,
        'settings_direct_input_enabled',
      );
      expect(SettingsPersistence.cjkModeKey, 'settings_cjk_mode');
      expect(
        SettingsPersistence.keepKeyboardOnEnterKey,
        'settings_keep_keyboard_on_enter',
      );
      expect(
        SettingsPersistence.showTerminalCursorKey,
        'settings_show_terminal_cursor',
      );
      expect(
        SettingsPersistence.openLinksDirectlyKey,
        'settings_open_links_directly',
      );
      expect(
        SettingsPersistence.experimentalHerdrCaretPositionEnabledKey,
        'settings_experimental_herdr_caret_position_enabled',
      );
      expect(
        SettingsPersistence.experimentalHerdrHyperlinksEnabledKey,
        'settings_experimental_herdr_hyperlinks_enabled',
      );
      expect(SettingsPersistence.invertPaneNavKey, 'settings_invert_pane_nav');
      expect(
        SettingsPersistence.scrollSendInputKey,
        'settings_scroll_send_input',
      );
      expect(
        SettingsPersistence.invertScrollSendDirectionKey,
        'settings_invert_scroll_send_direction',
      );
      expect(
        SettingsPersistence.autoFitZoomOnScrollSendKey,
        'settings_auto_fit_zoom_on_scroll_send',
      );
      expect(SettingsPersistence.languageKey, 'settings_language');
      expect(
        SettingsPersistence.imageRemotePathKey,
        'settings_image_remote_path',
      );
      expect(
        SettingsPersistence.imageOutputFormatKey,
        'settings_image_output_format',
      );
      expect(
        SettingsPersistence.imageJpegQualityKey,
        'settings_image_jpeg_quality',
      );
      expect(
        SettingsPersistence.imageResizePresetKey,
        'settings_image_resize_preset',
      );
      expect(SettingsPersistence.imageMaxWidthKey, 'settings_image_max_width');
      expect(
        SettingsPersistence.imageMaxHeightKey,
        'settings_image_max_height',
      );
      expect(
        SettingsPersistence.imagePathFormatKey,
        'settings_image_path_format',
      );
      expect(
        SettingsPersistence.imageAutoEnterKey,
        'settings_image_auto_enter',
      );
      expect(
        SettingsPersistence.imageBracketedPasteKey,
        'settings_image_bracketed_paste',
      );
      expect(
        SettingsPersistence.showKeyOverlayKey,
        'settings_show_key_overlay',
      );
      expect(
        SettingsPersistence.keyOverlayModifierKey,
        'settings_key_overlay_modifier',
      );
      expect(
        SettingsPersistence.keyOverlaySpecialKey,
        'settings_key_overlay_special',
      );
      expect(
        SettingsPersistence.keyOverlayArrowKey,
        'settings_key_overlay_arrow',
      );
      expect(
        SettingsPersistence.keyOverlayShortcutKey,
        'settings_key_overlay_shortcut',
      );
      expect(
        SettingsPersistence.keyOverlayPositionKey,
        'settings_key_overlay_position',
      );
      expect(
        SettingsPersistence.uploadConflictPolicyKey,
        'settings_upload_conflict_policy',
      );
      expect(
        SettingsPersistence.uploadConcurrencyKey,
        'settings_upload_concurrency',
      );
      expect(SettingsPersistence.uploadChunkKbKey, 'settings_upload_chunk_kb');
    });

    test('传图片前确认：键字符串沿用 settings_image_* 命名', () {
      expect(
        SettingsPersistence.imageSkipConfirmKey,
        'settings_image_skip_confirm',
      );
    });
  });

  group('SettingsPersistence.load', () {
    test('未保存时以默认值构造', () async {
      final persistence = SettingsPersistence();

      final settings = await persistence.load();

      // 代表字段的默认值（AppSettings 未实现 ==，故逐字段比较）。
      expect(settings.darkMode, true);
      expect(settings.fontSize, 14.0);
      expect(settings.language, 'system');
      expect(settings.scrollbackLines, 10000);
      expect(settings.uploadConflictPolicy, TransferConflictPolicy.prompt);
      expect(settings.uploadConcurrency, 2);
      expect(settings.uploadChunkKb, 256);
      // Issue #61：默认 false = 弹确认框（保持向后兼容）。
      expect(settings.openLinksDirectly, false);
    });

    test('恢复已保存的值（bool/double/int/String）', () async {
      SharedPreferences.setMockInitialValues({
        'settings_dark_mode': false,
        'settings_font_size': 16.0,
        'settings_zoom_factor': 1.5,
        'settings_scrollback': 5000,
        'settings_language': 'zh',
        'settings_upload_conflict_policy': 'autoRename',
      });
      final persistence = SettingsPersistence();

      final settings = await persistence.load();

      expect(settings.darkMode, isFalse);
      expect(settings.fontSize, 16.0);
      expect(settings.zoomFactor, 1.5);
      expect(settings.scrollbackLines, 5000);
      expect(settings.language, 'zh');
      expect(settings.uploadConflictPolicy, TransferConflictPolicy.autoRename);
    });

    test('uploadConflictPolicy 非法值回退为 prompt', () async {
      SharedPreferences.setMockInitialValues({
        'settings_upload_conflict_policy': 'invalid_value',
      });
      final persistence = SettingsPersistence();

      final settings = await persistence.load();

      expect(settings.uploadConflictPolicy, TransferConflictPolicy.prompt);
    });

    test('直接输入：Android 未保存时默认开', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final settings = await SettingsPersistence().load();

      expect(settings.directInputEnabled, isTrue);
    });

    test('直接输入：iOS 未保存时默认关', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);

      final settings = await SettingsPersistence().load();

      expect(settings.directInputEnabled, isFalse);
    });

    test('直接输入：已保存的值优先于平台默认', () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      SharedPreferences.setMockInitialValues({
        SettingsPersistence.directInputEnabledKey: false,
      });

      final settings = await SettingsPersistence().load();

      expect(settings.directInputEnabled, isFalse);
    });

    test('传图片前确认：未保存时默认关闭（每次上传都弹确认框）', () async {
      final settings = await SettingsPersistence().load();

      expect(settings.imageSkipConfirm, isFalse);
    });

    test('屏幕方向：未保存时默认跟随设备', () async {
      final settings = await SettingsPersistence().load();

      expect(settings.screenOrientation, 'auto');
    });

    test('屏幕方向：AppSettings 构造默认值跟随设备', () {
      expect(const AppSettings().screenOrientation, 'auto');
    });

    test('回车后保持键盘：未保存时默认开', () async {
      final settings = await SettingsPersistence().load();

      expect(settings.keepKeyboardOnEnter, isTrue);
    });

    test('回车后保持键盘：AppSettings 构造默认值开', () {
      expect(const AppSettings().keepKeyboardOnEnter, isTrue);
    });
  });

  group('SettingsPersistence.save', () {
    test('保存 bool 后重新读取恢复', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.darkModeKey, false);
      final settings = await persistence.load();

      expect(settings.darkMode, isFalse);
    });

    test('保存 openLinksDirectly 后重新读取恢复（Issue #61）', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.openLinksDirectlyKey, true);
      final settings = await persistence.load();

      expect(settings.openLinksDirectly, isTrue);
    });

    test('保存 double 后重新读取恢复', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.fontSizeKey, 18.0);
      final settings = await persistence.load();

      expect(settings.fontSize, 18.0);
    });

    test('保存 int 后重新读取恢复', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.uploadConcurrencyKey, 4);
      final settings = await persistence.load();

      expect(settings.uploadConcurrency, 4);
    });

    test('保存 String 后重新读取恢复', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.languageKey, 'en');
      final settings = await persistence.load();

      expect(settings.language, 'en');
    });

    test('传图片前确认：保存后重新读取可恢复', () async {
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.imageSkipConfirmKey, true);
      final settings = await persistence.load();

      expect(settings.imageSkipConfirm, isTrue);
    });

    test('保存其它键不会覆盖已存在的值，旧 ja 语言值迁移为 zh', () async {
      SharedPreferences.setMockInitialValues({'settings_language': 'ja'});
      final persistence = SettingsPersistence();

      await persistence.save(SettingsPersistence.darkModeKey, false);
      final settings = await persistence.load();

      expect(settings.language, 'zh');
      expect(settings.darkMode, isFalse);
    });
  });

  group('TransferConflictPolicy 持久化值转换', () {
    test('persistedValue 支持 autoRename/prompt 双向转换', () {
      expect(TransferConflictPolicy.autoRename.persistedValue, 'autoRename');
      expect(TransferConflictPolicy.prompt.persistedValue, 'prompt');
      expect(
        TransferConflictPolicy.fromPersisted('autoRename'),
        TransferConflictPolicy.autoRename,
      );
      expect(
        TransferConflictPolicy.fromPersisted('prompt'),
        TransferConflictPolicy.prompt,
      );
      expect(
        TransferConflictPolicy.fromPersisted(null),
        TransferConflictPolicy.prompt,
      );
      expect(
        TransferConflictPolicy.fromPersisted('unknown'),
        TransferConflictPolicy.prompt,
      );
    });
  });
}
