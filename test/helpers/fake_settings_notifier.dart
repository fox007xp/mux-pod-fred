import 'package:flutter_muxpod/providers/settings_provider.dart';

/// 避免异步 SharedPreferences / platform channel 调用的桩。
///
/// 测试中想固定 `keepScreenOn` 等值时使用 [settings] 参数。
class FakeSettingsNotifier extends SettingsNotifier {
  final AppSettings settings;

  FakeSettingsNotifier({
    this.settings = const AppSettings(keepScreenOn: false),
  });

  @override
  AppSettings build() => settings;

  @override
  Future<void> setKeepScreenOn(bool value) async {
    state = state.copyWith(keepScreenOn: value);
  }

  @override
  Future<void> setScrollSendInput(String value) async {
    state = state.copyWith(scrollSendInput: value);
  }

  @override
  Future<void> setInvertScrollSendDirection(bool value) async {
    state = state.copyWith(invertScrollSendDirection: value);
  }

  @override
  Future<void> setAutoFitZoomOnScrollSend(bool value) async {
    state = state.copyWith(autoFitZoomOnScrollSend: value);
  }

  @override
  Future<void> setExperimentalHerdrCaretPositionEnabled(bool value) async {
    state = state.copyWith(experimentalHerdrCaretPositionEnabled: value);
  }

  @override
  Future<void> setExperimentalHerdrHyperlinksEnabled(bool value) async {
    state = state.copyWith(experimentalHerdrHyperlinksEnabled: value);
  }

  @override
  Future<void> setZoomFactor(double value) async {
    state = state.copyWith(zoomFactor: value);
  }
}
