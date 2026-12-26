import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// iOS / macOS 点击麦克风按钮时，若缺少用途说明，系统会强制终止应用。
void main() {
  for (final path in ['ios/Runner/Info.plist', 'macos/Runner/Info.plist']) {
    test('$path declares microphone and speech recognition usage', () {
      final plist = File(path).readAsStringSync();

      expect(plist, contains('<key>NSMicrophoneUsageDescription</key>'));
      expect(plist, contains('<key>NSSpeechRecognitionUsageDescription</key>'));
    });
  }
}
