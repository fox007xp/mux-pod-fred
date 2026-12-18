import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// iOS / macOS でマイクボタンをタップした際、用途説明が無いと OS がアプリを強制終了する。
void main() {
  for (final path in ['ios/Runner/Info.plist', 'macos/Runner/Info.plist']) {
    test('$path declares microphone and speech recognition usage', () {
      final plist = File(path).readAsStringSync();

      expect(plist, contains('<key>NSMicrophoneUsageDescription</key>'));
      expect(
        plist,
        contains('<key>NSSpeechRecognitionUsageDescription</key>'),
      );
    });
  }
}
