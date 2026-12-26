/// 定义应用设置的不可变状态模型（enum + 41 个字段值对象 + copyWith）。
library;

import '../services/background/power_policy.dart';
export '../services/background/power_policy.dart'
    show BackgroundMode, NetworkKind;

/// keepalive 全局设置的预设值（秒）。
///
/// settings 页面的 picker（keep_alive_timeout_picker）和持久化校验
/// （[AppSettings.keepAliveTimeoutFromPersisted]）共用同一组候选值。
const List<int> keepAliveTimeoutPresets = [5, 10, 15, 20, 30, 60];

/// 上传时的文件名冲突策略（#41）。
/// - [prompt]：默认。冲突时用弹窗确认覆盖/重命名/取消
/// - [autoRename]：不确认，自动重命名（generateUniqueName）
enum TransferConflictPolicy {
  prompt,
  autoRename;

  /// SharedPreferences 持久化值。
  String get persistedValue =>
      this == TransferConflictPolicy.autoRename ? 'autoRename' : 'prompt';

  /// 从持久化值恢复（非法值回退到默认的 prompt）。
  static TransferConflictPolicy fromPersisted(String? value) {
    return value == 'autoRename'
        ? TransferConflictPolicy.autoRename
        : TransferConflictPolicy.prompt;
  }
}

/// 应用设置
class AppSettings {
  final bool darkMode;

  /// 主题模式（'dark' / 'light' / 'system'）。
  /// [darkMode] 为兼容旧键，在非 system 时与该值同步。
  final String themeMode;
  final double fontSize;
  final String fontFamily;
  final bool keepScreenOn;
  final BackgroundMode mobileBackgroundMode;
  final BackgroundMode wifiBackgroundMode;
  final BackgroundMode unknownBackgroundMode;

  /// 屏幕方向：'auto'（跟随设备）/ 'portrait' / 'landscape'
  final String screenOrientation;

  /// 最大刷新率：'auto'（交给系统/最高）/ '120' / '90' / '60'
  final String refreshRate;
  final int scrollbackLines;
  final double minFontSize;

  /// 双指缩放倍率（1.0 = 原倍，持久化）
  final double zoomFactor;

  /// 显示调整模式：'none', 'autoFit', 'autoResize'
  final String adjustMode;

  /// DirectInput 模式（输入的字符立即发送到终端）
  final bool directInputEnabled;

  /// CJK Mode：是否沿用旧版（v0.7.0-pre4）的 DirectInput 行为，
  /// 即每次 IME 上屏都发送全文并清空输入框。
  /// 用于规避 iOS 的 CJK 系 IME 产生的重复发送（设置 UI 仅 iOS 显示）。
  final bool cjkMode;

  /// DirectInput：Enter 发送后是否保持软键盘打开。
  final bool keepKeyboardOnEnter;

  /// 终端光标的显示设置
  final bool showTerminalCursor;

  /// 直接打开 OSC 8 链接，不弹确认弹窗。
  /// 默认 false = 显示确认弹窗（Issue #61、向后兼容）。
  final bool openLinksDirectly;

  /// 实验性：在 Herdr 连接下获取光标位置快照
  /// （Phase 1 只有开关和 UI，行为在 Phase 2/3 实现）
  // inventory: SETTINGS-HERDR-CARET-001
  final bool experimentalHerdrCaretPositionEnabled;

  /// 实验性：在 Herdr 连接下显示 OSC 8 超链接并支持点击。
  /// 用一个开关同时控制普通显示和滚动模式两种获取。
  final bool experimentalHerdrHyperlinksEnabled;

  /// pane 导航方向反转
  final bool invertPaneNavigation;

  /// 滚动发送的方式：'wheel'（鼠标滚轮 SGR 1006）/ 'key'（PgUp/PgDn）
  // inventory: SETTINGS-SCROLL-SEND-001
  final String scrollSendInput;

  /// 滚动发送方向反转（ON 时上拖 = 发送向下滚动）
  // inventory: SETTINGS-INVERT-SCROLL-001
  final bool invertScrollSendDirection;

  /// 滚动发送模式下临时缩小缩放，让整个终端能放进屏幕
  // inventory: SETTINGS-AUTO-FIT-ZOOM-001
  final bool autoFitZoomOnScrollSend;

  /// 显示语言：'system'（跟随设备）/ 'zh' / 'en'
  final String language;

  // --- 键位浮层设置 ---
  /// 键位浮层总开关
  final bool showKeyOverlay;

  /// 键位浮层：修饰键组合（Ctrl+x, Alt+x, Shift+x）
  final bool keyOverlayModifier;

  /// 键位浮层：单独的特殊键（ESC, TAB, ENTER, S-Enter）
  final bool keyOverlaySpecial;

  /// 键位浮层：方向键
  final bool keyOverlayArrow;

  /// 键位浮层：快捷键（/, -, 1-4）
  final bool keyOverlayShortcut;

  /// 键位浮层：显示位置
  final String keyOverlayPosition;

  // --- 图片传输设置 ---
  final String imageRemotePath;
  final String imageOutputFormat;
  final int imageJpegQuality;
  final String
  imageResizePreset; // 'original'/'small'/'medium'/'large'/'custom'
  final int imageMaxWidth;
  final int imageMaxHeight;
  final String imagePathFormat;
  final bool imageAutoEnter;
  final bool imageBracketedPaste;

  /// 传图片前是否跳过确认框（确认框里勾选"记住这些设置"并上传成功后为 true）
  final bool imageSkipConfirm;

  // --- 文件传输设置（#41） ---
  /// 上传时的文件名冲突策略
  final TransferConflictPolicy uploadConflictPolicy;

  /// 并发上传数
  final int uploadConcurrency;

  /// 上传写入的块大小（KB）
  final int uploadChunkKb;

  /// SSH keepalive 的探测超时（秒）。
  ///
  /// null = 自动（交给传输层的自动公式、默认）。
  /// 可用的取值只有 [keepAliveTimeoutPresets]。
  final int? keepAliveTimeoutSeconds;

  const AppSettings({
    this.darkMode = true,
    this.themeMode = 'dark',
    this.fontSize = 14.0,
    this.fontFamily = 'JetBrains Mono',
    this.keepScreenOn = true,
    this.mobileBackgroundMode = BackgroundMode.connection,
    this.wifiBackgroundMode = BackgroundMode.connection,
    this.unknownBackgroundMode = BackgroundMode.connection,
    this.screenOrientation = 'auto',
    this.refreshRate = 'auto',
    this.scrollbackLines = 10000,
    this.minFontSize = 8.0,
    this.zoomFactor = 1.0,
    this.adjustMode = 'autoFit',
    this.directInputEnabled = false,
    this.cjkMode = false,
    this.keepKeyboardOnEnter = true,
    this.showTerminalCursor = true,
    this.openLinksDirectly = false,
    // inventory: SETTINGS-HERDR-CARET-002
    this.experimentalHerdrCaretPositionEnabled = false,
    this.experimentalHerdrHyperlinksEnabled = false,
    this.invertPaneNavigation = false,
    // inventory: SETTINGS-SCROLL-SEND-002
    this.scrollSendInput = 'wheel',
    // inventory: SETTINGS-INVERT-SCROLL-002
    this.invertScrollSendDirection = false,
    // inventory: SETTINGS-AUTO-FIT-ZOOM-002
    this.autoFitZoomOnScrollSend = false,
    this.language = 'system',
    this.showKeyOverlay = true,
    this.keyOverlayModifier = true,
    this.keyOverlaySpecial = true,
    this.keyOverlayArrow = true,
    this.keyOverlayShortcut = true,
    this.keyOverlayPosition = 'aboveKeyboard',
    this.imageRemotePath = '/tmp/muxpod/',
    this.imageOutputFormat = 'original',
    this.imageJpegQuality = 85,
    this.imageResizePreset = 'original',
    this.imageMaxWidth = 1920,
    this.imageMaxHeight = 1080,
    this.imagePathFormat = '{path}',
    this.imageAutoEnter = false,
    this.imageBracketedPaste = false,
    this.imageSkipConfirm = false,
    this.uploadConflictPolicy = TransferConflictPolicy.prompt,
    this.uploadConcurrency = 2,
    this.uploadChunkKb = 256,
    this.keepAliveTimeoutSeconds,
  });

  BackgroundMode backgroundModeFor(NetworkKind network) => switch (network) {
    NetworkKind.mobile => mobileBackgroundMode,
    NetworkKind.wifi => wifiBackgroundMode,
    NetworkKind.unknown => unknownBackgroundMode,
  };

  bool get isAutoFit => adjustMode == 'autoFit';
  bool get isAutoResize => adjustMode == 'autoResize';

  AppSettings copyWith({
    bool? darkMode,
    String? themeMode,
    double? fontSize,
    String? fontFamily,
    bool? keepScreenOn,
    BackgroundMode? mobileBackgroundMode,
    BackgroundMode? wifiBackgroundMode,
    BackgroundMode? unknownBackgroundMode,
    String? screenOrientation,
    String? refreshRate,
    int? scrollbackLines,
    double? minFontSize,
    double? zoomFactor,
    String? adjustMode,
    bool? directInputEnabled,
    bool? cjkMode,
    bool? keepKeyboardOnEnter,
    bool? showTerminalCursor,
    bool? openLinksDirectly,
    // inventory: SETTINGS-HERDR-CARET-003
    bool? experimentalHerdrCaretPositionEnabled,
    bool? experimentalHerdrHyperlinksEnabled,
    bool? invertPaneNavigation,
    // inventory: SETTINGS-SCROLL-SEND-003
    String? scrollSendInput,
    // inventory: SETTINGS-INVERT-SCROLL-003
    bool? invertScrollSendDirection,
    // inventory: SETTINGS-AUTO-FIT-ZOOM-003
    bool? autoFitZoomOnScrollSend,
    String? language,
    bool? showKeyOverlay,
    bool? keyOverlayModifier,
    bool? keyOverlaySpecial,
    bool? keyOverlayArrow,
    bool? keyOverlayShortcut,
    String? keyOverlayPosition,
    String? imageRemotePath,
    String? imageOutputFormat,
    int? imageJpegQuality,
    String? imageResizePreset,
    int? imageMaxWidth,
    int? imageMaxHeight,
    String? imagePathFormat,
    bool? imageAutoEnter,
    bool? imageBracketedPaste,
    bool? imageSkipConfirm,
    TransferConflictPolicy? uploadConflictPolicy,
    int? uploadConcurrency,
    int? uploadChunkKb,
    int? keepAliveTimeoutSeconds,
    bool clearKeepAliveTimeout = false,
  }) {
    return AppSettings(
      darkMode: darkMode ?? this.darkMode,
      themeMode: themeMode ?? this.themeMode,
      fontSize: fontSize ?? this.fontSize,
      fontFamily: fontFamily ?? this.fontFamily,
      keepScreenOn: keepScreenOn ?? this.keepScreenOn,
      mobileBackgroundMode: mobileBackgroundMode ?? this.mobileBackgroundMode,
      wifiBackgroundMode: wifiBackgroundMode ?? this.wifiBackgroundMode,
      unknownBackgroundMode:
          unknownBackgroundMode ?? this.unknownBackgroundMode,
      screenOrientation: screenOrientation ?? this.screenOrientation,
      refreshRate: refreshRate ?? this.refreshRate,
      scrollbackLines: scrollbackLines ?? this.scrollbackLines,
      minFontSize: minFontSize ?? this.minFontSize,
      zoomFactor: zoomFactor ?? this.zoomFactor,
      adjustMode: adjustMode ?? this.adjustMode,
      directInputEnabled: directInputEnabled ?? this.directInputEnabled,
      cjkMode: cjkMode ?? this.cjkMode,
      keepKeyboardOnEnter: keepKeyboardOnEnter ?? this.keepKeyboardOnEnter,
      showTerminalCursor: showTerminalCursor ?? this.showTerminalCursor,
      openLinksDirectly: openLinksDirectly ?? this.openLinksDirectly,
      // inventory: SETTINGS-HERDR-CARET-004
      experimentalHerdrCaretPositionEnabled:
          experimentalHerdrCaretPositionEnabled ??
          this.experimentalHerdrCaretPositionEnabled,
      experimentalHerdrHyperlinksEnabled:
          experimentalHerdrHyperlinksEnabled ??
          this.experimentalHerdrHyperlinksEnabled,
      invertPaneNavigation: invertPaneNavigation ?? this.invertPaneNavigation,
      scrollSendInput: scrollSendInput ?? this.scrollSendInput,
      invertScrollSendDirection:
          invertScrollSendDirection ?? this.invertScrollSendDirection,
      autoFitZoomOnScrollSend:
          autoFitZoomOnScrollSend ?? this.autoFitZoomOnScrollSend,
      language: language ?? this.language,
      showKeyOverlay: showKeyOverlay ?? this.showKeyOverlay,
      keyOverlayModifier: keyOverlayModifier ?? this.keyOverlayModifier,
      keyOverlaySpecial: keyOverlaySpecial ?? this.keyOverlaySpecial,
      keyOverlayArrow: keyOverlayArrow ?? this.keyOverlayArrow,
      keyOverlayShortcut: keyOverlayShortcut ?? this.keyOverlayShortcut,
      keyOverlayPosition: keyOverlayPosition ?? this.keyOverlayPosition,
      imageRemotePath: imageRemotePath ?? this.imageRemotePath,
      imageOutputFormat: imageOutputFormat ?? this.imageOutputFormat,
      imageJpegQuality: imageJpegQuality ?? this.imageJpegQuality,
      imageResizePreset: imageResizePreset ?? this.imageResizePreset,
      imageMaxWidth: imageMaxWidth ?? this.imageMaxWidth,
      imageMaxHeight: imageMaxHeight ?? this.imageMaxHeight,
      imagePathFormat: imagePathFormat ?? this.imagePathFormat,
      imageAutoEnter: imageAutoEnter ?? this.imageAutoEnter,
      imageBracketedPaste: imageBracketedPaste ?? this.imageBracketedPaste,
      imageSkipConfirm: imageSkipConfirm ?? this.imageSkipConfirm,
      uploadConflictPolicy: uploadConflictPolicy ?? this.uploadConflictPolicy,
      uploadConcurrency: uploadConcurrency ?? this.uploadConcurrency,
      uploadChunkKb: uploadChunkKb ?? this.uploadChunkKb,
      keepAliveTimeoutSeconds: clearKeepAliveTimeout
          ? null
          : (keepAliveTimeoutSeconds ?? this.keepAliveTimeoutSeconds),
    );
  }

  /// 从持久化值恢复 [AppSettings.keepAliveTimeoutSeconds]。
  ///
  /// 预设外的值和类型不符一律回退为 null（自动）。
  static int? keepAliveTimeoutFromPersisted(Object? value) {
    return value is int && keepAliveTimeoutPresets.contains(value)
        ? value
        : null;
  }
}
