import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('AndroidManifest.xml disables backup with allowBackup=false', () {
    final manifest = File(
      'android/app/src/main/AndroidManifest.xml',
    ).readAsStringSync();

    expect(
      manifest,
      contains('android:allowBackup="false"'),
      reason: '为防止密钥数据被备份恢复（产生损坏密钥），必须设置 allowBackup="false"',
    );
  });
}
