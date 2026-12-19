import 'package:flutter_muxpod/services/speech/speech_input_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// `PlatformSpeechInputService` 的错误码透传（审计项 13）。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('未初始化时 listen 失败，上报的错误码不命中"没有听到语音"', () async {
    final service = PlatformSpeechInputService();
    String? reported;
    await service.listen(
      onResult: (text, isFinal) {},
      onError: (errorCode) => reported = errorCode,
    );

    expect(reported, isNotNull);
    expect(reported, isNot(anyOf('error_no_match', 'error_speech_timeout')));
  });
}
