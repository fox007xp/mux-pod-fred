import 'package:flutter/material.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_overlays.dart';
import 'package:flutter_muxpod/services/backend/domain/multiplexer_backend.dart';
import 'package:flutter_test/flutter_test.dart';

/// 未连接横幅右侧显示当前后端名（审计项 24）。
void main() {
  Widget build(MultiplexerBackendKind backendKind) {
    return MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: Scaffold(
        body: DisconnectedBanner(isDark: true, backendKind: backendKind),
      ),
    );
  }

  testWidgets('tmux 连接断开时显示 tmux', (tester) async {
    await tester.pumpWidget(build(MultiplexerBackendKind.tmux));

    expect(find.text('tmux'), findsOneWidget);
    expect(find.text('herdr'), findsNothing);
    expect(find.text('Herdr'), findsNothing);
  });

  testWidgets('herdr 连接断开时显示 herdr', (tester) async {
    await tester.pumpWidget(build(MultiplexerBackendKind.herdr));

    expect(find.text('herdr'), findsOneWidget);
    expect(find.text('tmux'), findsNothing);
    expect(find.text('Herdr'), findsNothing);
  });

  testWidgets('后端未确定时不显示后端名', (tester) async {
    await tester.pumpWidget(build(MultiplexerBackendKind.unknown));

    expect(find.text('tmux'), findsNothing);
    expect(find.text('herdr'), findsNothing);
    expect(find.text('Herdr'), findsNothing);
  });

  testWidgets('横幅仍然说明未连接', (tester) async {
    final l10n = lookupAppLocalizations(const Locale('en'));
    await tester.pumpWidget(build(MultiplexerBackendKind.tmux));

    expect(find.text(l10n.termDisconnectedBanner), findsOneWidget);
  });
}
