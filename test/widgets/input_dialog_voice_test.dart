import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/terminal/input_dialog_content.dart';
import 'package:flutter_muxpod/services/speech/speech_input_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 音声認識の差し替え実装（プラットフォーム依存なし）。
class FakeSpeechInputService implements SpeechInputService {
  FakeSpeechInputService({this.available = true, this.initializeGate});

  final bool available;

  /// 传入时 [initialize] 等它完成，用来模拟耗时的初始化。
  final Completer<bool>? initializeGate;

  int listenCalls = 0;
  int stopCalls = 0;
  void Function(String text, bool isFinal)? onResult;
  void Function(String errorCode)? onError;

  @override
  bool get isListening => listenCalls > stopCalls;

  @override
  Future<bool> initialize() async {
    final gate = initializeGate;
    return gate != null ? gate.future : available;
  }

  @override
  Future<void> listen({
    required void Function(String text, bool isFinal) onResult,
    required void Function(String errorCode) onError,
    String? localeId,
  }) async {
    listenCalls++;
    this.onResult = onResult;
    this.onError = onError;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

Widget _buildWidget({
  String initialValue = '',
  required SpeechInputService speech,
  void Function(String value)? onValueChanged,
}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: buildInputDialogContentForTesting(
        initialValue: initialValue,
        speech: speech,
        onValueChanged: onValueChanged ?? (_) {},
        onSend: (_) async {},
      ),
    ),
  );
}

/// 按生产方式把面板放进 modal bottom sheet（页面级 SnackBar 会被面板盖住）。
Widget _buildSheetApp({required SpeechInputService speech}) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(
      body: Builder(
        builder: (context) => TextButton(
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            builder: (_) => buildInputDialogContentForTesting(
              speech: speech,
              onValueChanged: (_) {},
              onSend: (_) async {},
            ),
          ),
          child: const Text('open'),
        ),
      ),
    ),
  );
}

/// 语音提示必须显示在面板内部（`InputDialogContent` 的子树里）。
Finder _inPanel(String text) => find.descendant(
  of: find.byType(InputDialogContent),
  matching: find.text(text),
);

void main() {
  final l10n = lookupAppLocalizations(const Locale('en'));

  testWidgets('点麦克风开始监听，识别结果追加到已有文本后面', (tester) async {
    final speech = FakeSpeechInputService();
    String? lastValue;
    await tester.pumpWidget(
      _buildWidget(
        initialValue: 'ls',
        speech: speech,
        onValueChanged: (v) => lastValue = v,
      ),
    );
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    expect(speech.listenCalls, 1);

    speech.onResult!('查看文件', false);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'ls查看文件');
    expect(lastValue, 'ls查看文件');
  });

  testWidgets('最终结果到来后自动停止监听', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onResult!('你好', true);
    await tester.pump();

    expect(speech.stopCalls, 1);
    expect(find.byIcon(Icons.mic_none), findsOneWidget);
  });

  testWidgets('识别出错时停止监听，在面板内提示出错，面板保持打开', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onError!('error_client');
    await tester.pump();

    expect(speech.stopCalls, 1);
    expect(_inPanel(l10n.termVoiceError), findsOneWidget);
    expect(_inPanel(l10n.termVoiceNoSpeech), findsNothing);
    expect(find.byType(SnackBar), findsNothing);
    expect(find.byType(InputDialogContent), findsOneWidget);
  });

  for (final code in const ['error_no_match', 'error_speech_timeout']) {
    testWidgets('没有听到语音（$code）时提示再点一次，而不是笼统的出错', (tester) async {
      final speech = FakeSpeechInputService();
      await tester.pumpWidget(_buildWidget(speech: speech));
      await tester.pump();

      await tester.tap(find.byIcon(Icons.mic_none));
      await tester.pump();
      speech.onError!(code);
      await tester.pump();

      expect(speech.stopCalls, 1);
      expect(_inPanel(l10n.termVoiceNoSpeech), findsOneWidget);
      expect(_inPanel(l10n.termVoiceError), findsNothing);
    });
  }

  testWidgets('再次开始语音时清掉上一轮的提示', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onError!('error_no_match');
    await tester.pump();
    expect(_inPanel(l10n.termVoiceNoSpeech), findsOneWidget);

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();

    expect(speech.listenCalls, 2);
    expect(_inPanel(l10n.termVoiceNoSpeech), findsNothing);
  });

  testWidgets('语音不可用的提示显示在面板内部，不走页面级 SnackBar', (tester) async {
    final speech = FakeSpeechInputService(available: false);
    await tester.pumpWidget(_buildSheetApp(speech: speech));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();

    expect(speech.listenCalls, 0);
    expect(_inPanel(l10n.termVoiceUnavailable), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('识别出错的提示显示在面板内部，不走页面级 SnackBar', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildSheetApp(speech: speech));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onError!('error_no_match');
    await tester.pump();

    expect(_inPanel(l10n.termVoiceNoSpeech), findsOneWidget);
    expect(find.byType(SnackBar), findsNothing);
  });

  testWidgets('设备不支持时提示改用输入法麦克风，且不开始监听', (tester) async {
    final speech = FakeSpeechInputService(available: false);
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();

    expect(speech.listenCalls, 0);
    expect(find.text(l10n.termVoiceUnavailable), findsOneWidget);
  });

  testWidgets('识别期间手动改过输入框后，识别结果不覆盖手改内容并让位', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(initialValue: 'ls', speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onResult!('查看', false);
    await tester.pump();

    final field = tester.widget<TextField>(find.byType(TextField));
    expect(field.controller!.text, 'ls查看');

    // 用户在识别过程中手动追加了内容
    field.controller!.text = 'ls查看 /tmp';
    await tester.pump();

    speech.onResult!('查看文件', false);
    await tester.pump();

    expect(field.controller!.text, 'ls查看 /tmp');
    expect(speech.stopCalls, 1);
  });

  testWidgets('停止监听后迟到的识别结果被丢弃', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(initialValue: 'ls', speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    speech.onResult!('查看文件', true);
    await tester.pump();
    expect(speech.stopCalls, 1);

    final field = tester.widget<TextField>(find.byType(TextField));
    field.controller!.text = 'ls查看文件 /tmp';
    await tester.pump();

    // 平台在 stop() 之后仍可能补发一条 final
    speech.onResult!('查看文件', true);
    await tester.pump();

    expect(field.controller!.text, 'ls查看文件 /tmp');
  });

  testWidgets('初始化期间连点两次只开始一次监听', (tester) async {
    final gate = Completer<bool>();
    final speech = FakeSpeechInputService(initializeGate: gate);
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    // 第二次点击发生在第一次的 initialize() 返回之前
    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    gate.complete(true);
    await tester.pump();

    expect(speech.listenCalls, 1);
  });

  testWidgets('对话框关闭时停止监听', (tester) async {
    final speech = FakeSpeechInputService();
    await tester.pumpWidget(_buildWidget(speech: speech));
    await tester.pump();

    await tester.tap(find.byIcon(Icons.mic_none));
    await tester.pump();
    expect(speech.stopCalls, 0);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();

    expect(speech.stopCalls, 1);
  });
}
