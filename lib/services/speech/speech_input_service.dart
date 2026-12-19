import 'package:speech_to_text/speech_to_text.dart';

/// 语音输入的抽象接口：把平台实现和测试替身分开。
abstract class SpeechInputService {
  /// 是否正在监听。
  bool get isListening;

  /// 初始化语音识别。返回 `false` 表示权限被拒绝或设备不支持。
  Future<bool> initialize();

  /// 开始监听。[onResult] 收到识别文本和是否为最终结果，[onError] 在识别出错时触发，
  /// 参数是平台错误码（如 `error_no_match`、`error_speech_timeout`）。
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String errorCode) onError,
    String? localeId,
  });

  /// 停止监听。
  Future<void> stop();
}

/// 基于 speech_to_text 的实现（Android 走系统 SpeechRecognizer）。
class PlatformSpeechInputService implements SpeechInputService {
  final SpeechToText _speech = SpeechToText();
  bool _initialized = false;
  void Function(String errorCode)? _onError;

  @override
  bool get isListening => _speech.isListening;

  @override
  Future<bool> initialize() async {
    if (_initialized) return _speech.isAvailable;
    try {
      // 不走蓝牙耳机路径，避免额外申请蓝牙权限。
      _initialized = await _speech.initialize(
        onError: (error) => _onError?.call(error.errorMsg),
        onStatus: (_) {},
        options: [SpeechToText.androidNoBluetooth],
      );
    } catch (_) {
      _initialized = false;
    }
    return _initialized;
  }

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String errorCode) onError,
    String? localeId,
  }) async {
    _onError = onError;
    try {
      await _speech.listen(
        onResult: (result) =>
            onResult(result.recognizedWords, result.finalResult),
        listenOptions: SpeechListenOptions(localeId: localeId),
      );
    } catch (_) {
      // 这里没有平台错误码。传空串：它不命中"没有听到语音"的错误码，按一般出错提示。
      onError('');
    }
  }

  @override
  Future<void> stop() async {
    _onError = null;
    await _speech.stop();
  }
}
