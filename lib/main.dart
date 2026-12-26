import 'dart:async';

import 'services/background/background_power_scope.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:flutter_muxpod/providers/connection_provider.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/l10n/app_localizations.dart';
import 'package:flutter_muxpod/l10n/l10n_ext.dart';
import 'package:flutter_muxpod/screens/home_screen.dart';
import 'package:flutter_muxpod/screens/terminal/terminal_screen.dart';
import 'package:flutter_muxpod/services/deep_link/deep_link_service.dart';
import 'package:flutter_muxpod/services/license_service.dart';
import 'package:flutter_muxpod/theme/app_theme.dart';
import 'package:flutter_muxpod/features/updater/updater.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();

  // release 构建下禁用 debugPrint（消除日志 I/O 与节流造成的主线程负载）
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }

  // 注册字体许可证
  LicenseService.registerLicenses();

  // 状态栏透明
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
    ),
  );

  runApp(const ProviderScope(child: BackgroundPowerScope(child: MyApp())));
}

class MyApp extends ConsumerStatefulWidget {
  const MyApp({super.key});

  @override
  ConsumerState<MyApp> createState() => _MyAppState();
}

class _MyAppState extends ConsumerState<MyApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  final _deepLinkService = DeepLinkService();
  StreamSubscription<DeepLinkData>? _linkSubscription;
  bool _initialLinkHandled = false;

  @override
  void initState() {
    super.initState();
    _initDeepLinks();
  }

  Future<void> _initDeepLinks() async {
    // 无论初始化成功与否都要设置热链接监听
    _linkSubscription = _deepLinkService.linkStream.listen(_handleDeepLink);

    await _deepLinkService.initialize();

    // 冷启动的初始链接在连接数据加载完成后处理
    if (_deepLinkService.initialLink != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _waitForConnectionsAndHandleInitialLink();
      });
    }
  }

  Future<void> _waitForConnectionsAndHandleInitialLink() async {
    if (_initialLinkHandled) return;

    // 等待连接数据加载完成（最长 3 秒）
    for (int i = 0; i < 30; i++) {
      final state = ref.read(connectionsProvider);
      if (!state.isLoading) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }

    // 等待 navigator 准备就绪（最长 1 秒）
    for (int i = 0; i < 10; i++) {
      if (_navigatorKey.currentState != null) break;
      await Future.delayed(const Duration(milliseconds: 100));
    }

    final initialLink = _deepLinkService.initialLink;
    if (initialLink != null && !_initialLinkHandled) {
      _initialLinkHandled = true;
      _handleDeepLink(initialLink);
    }
  }

  void _handleDeepLink(DeepLinkData data) {
    if (!data.hasTarget) return;

    final navigator = _navigatorKey.currentState;
    if (navigator == null) return;

    final server = data.server;
    if (server == null) return;

    final connection = ref
        .read(connectionsProvider.notifier)
        .findByDeepLinkIdOrName(server);

    if (connection == null) {
      ScaffoldMessenger.maybeOf(navigator.context)?.showSnackBar(
        SnackBar(
          content: Text(navigator.context.l10n.appServerNotFound(server)),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    // 先把现有路由退回到首页
    navigator.popUntil((route) => route.isFirst);

    // 在下一帧 push（必须等 popUntil 触发的 TerminalScreen.dispose()
    // 完成之后再执行，否则 ref.read 会因 _elements assertion 失败）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = _navigatorKey.currentState;
      if (nav == null) return;

      nav.push(
        MaterialPageRoute(
          builder: (context) => TerminalScreen(
            connectionId: connection.id,
            sessionName: data.session,
            deepLinkWindowName: data.window,
            deepLinkPaneIndex: data.pane,
          ),
        ),
      );
    });
  }

  @override
  void dispose() {
    _linkSubscription?.cancel();
    _deepLinkService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(settingsProvider);

    // 在 settings 的语言设置解析完成后设置 Intl.defaultLocale
    // （'system' 解析为设备 locale 的 languageCode）
    Intl.defaultLocale = settings.language == 'system'
        ? PlatformDispatcher.instance.locale.languageCode
        : settings.language;

    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'MuxPod',
      theme: AppTheme.light,
      darkTheme: AppTheme.dark,
      themeMode: resolveAppThemeMode(settings.themeMode),
      // 语言设置：'system' 时跟随设备 locale，否则按显式指定
      locale: settings.language == 'system' ? null : Locale(settings.language),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      // languageCode 命中 supportedLocales 就采用它，否则用 en
      localeResolutionCallback: (locale, supportedLocales) {
        for (final supported in supportedLocales) {
          if (supported.languageCode == locale?.languageCode) {
            return supported;
          }
        }
        return const Locale('en');
      },
      home: const UpdateCheckGate(child: HomeScreen()),
      debugShowCheckedModeBanner: false,
    );
  }
}

/// 把 AppSettings.themeMode 字符串转换为 Flutter 的 [ThemeMode]。
/// 非法值与未知值回退到原有的默认值 dark。
ThemeMode resolveAppThemeMode(String mode) => switch (mode) {
  'light' => ThemeMode.light,
  'system' => ThemeMode.system,
  _ => ThemeMode.dark,
};
