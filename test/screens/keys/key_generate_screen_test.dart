// 生成密钥成功后的提示带"复制公钥"动作。
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/keys/key_generate_screen.dart';
import 'package:flutter_muxpod/services/keychain/secure_storage.dart';

/// 在宿主页面上 push 打开生成页。成功后生成页会 pop，提示显示在宿主页面上。
Future<void> _openGenerateScreen(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  SecureStorageService.setTestValues(const {});
  addTearDown(() => SecureStorageService.setTestValues(null));

  await tester.pumpWidget(
    ProviderScope(
      child: MaterialApp(
        locale: const Locale('ja'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (context) => const KeyGenerateScreen(),
                  ),
                ),
                child: const Text('OPEN GENERATOR'),
              ),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('OPEN GENERATOR'));
  await tester.pumpAndSettle();
  expect(find.byType(KeyGenerateScreen), findsOneWidget);
}

/// 记录写到剪贴板的文字，返回读取上次写入值的函数。
String? Function() _captureClipboard(WidgetTester tester) {
  String? text;
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'Clipboard.setData') {
        final arguments = call.arguments as Map<Object?, Object?>;
        text = arguments['text'] as String?;
      }
      return null;
    },
  );
  addTearDown(
    () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      null,
    ),
  );
  return () => text;
}

void main() {
  testWidgets(
    'success message offers Copy Public Key and copies the public key',
    (tester) async {
      final clipboardText = _captureClipboard(tester);
      await _openGenerateScreen(tester);

      await tester.enterText(find.byType(TextFormField), 'deploy-key');
      await tester.tap(find.text('生成'));
      await tester.pumpAndSettle();

      // 生成成功：生成页关闭，宿主页面上显示带动作的提示。
      expect(find.byType(KeyGenerateScreen), findsNothing);
      expect(find.text('鍵「deploy-key」を生成しました'), findsOneWidget);
      expect(find.text('公開鍵をコピー'), findsOneWidget);

      await tester.tap(find.text('公開鍵をコピー'));
      await tester.pumpAndSettle();

      // 剪贴板里是刚生成的那把密钥的公钥。
      final prefs = await SharedPreferences.getInstance();
      final stored =
          jsonDecode(prefs.getString('ssh_keys_meta')!) as List<dynamic>;
      expect(
        clipboardText(),
        (stored.single as Map<String, dynamic>)['publicKey'],
      );
      expect(find.text('公開鍵をクリップボードにコピーしました'), findsOneWidget);
    },
  );
}
