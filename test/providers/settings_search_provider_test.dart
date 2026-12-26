// 设置搜索 Provider（settings_search_provider.dart）的单元测试。
//
// 纯 Dart + ProviderContainer（不挂载 Widget）。由于 settingsSearchIndexProvider
// 只 watch settingsProvider.language，因此 mock SharedPreferences 后
// 即可用 ProviderContainer 直接测试。
//
// 验证对象（計画 §L3 P2-C6）:
// - 大小写无关 contains 匹配：标题、说明、分类名、选项值标签
// - 跨语言匹配（中英文双标签对照搜索）
// - 结果排序（当前语言命中优先、分类顺序、order 顺序）
// - 切换语言触发索引重建（仅 watch language，改查询或开关不重建）
// - 查询词跨页面保持（非 autoDispose）
// - 空查询返回空列表 / 受开关控制项（Overlay Position）仍可被搜到
library;

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:flutter_muxpod/l10n/l10n_lookup.dart';
import 'package:flutter_muxpod/providers/settings_provider.dart';
import 'package:flutter_muxpod/screens/settings/search/settings_search_provider.dart';
import 'package:flutter_muxpod/screens/settings/settings_category.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ProviderContainer container;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    // 把 settingsProvider.build()/_loadSettings() 内的 SystemChrome 调用 mock 为空操作
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async => null);
    container = ProviderContainer();
    // 触发 build()（默认 language 为 'system'）。
    // _loadSettings 是 fire-and-forget 异步执行，必须等它完成后再断言
    // （规避与 TEST-SETTINGS-PROVIDER-001 相同的不稳定因素 R-1）。
    container.read(settingsProvider);
    await pumpEventQueue();
  });

  tearDown(() {
    container.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    // 重置 l10n 语言缓存，避免影响其它测试。
    setCachedLanguage(null);
  });

  Future<void> setLanguage(String language) async {
    await container.read(settingsProvider.notifier).setLanguage(language);
  }

  Future<void> setQuery(String query) async {
    container.read(settingsSearchProvider.notifier).setQuery(query);
  }

  /// 取出过滤结果的命中条目 id 列表（取 item.id）。
  List<String> hitIds() =>
      container.read(filteredSettingsProvider).map((h) => h.item.id).toList();

  group('settingsSearchProvider 基本', () {
    test('空查询返回空列表', () {
      expect(container.read(settingsSearchProvider), '');
      expect(container.read(filteredSettingsProvider), isEmpty);
    });

    test('纯空白字符查询也返回空列表（保持默认列表展示）', () async {
      await setQuery('   ');
      expect(container.read(filteredSettingsProvider), isEmpty);
    });

    test('setQuery / clear 设置的查询词能保持（非 autoDispose）', () async {
      await setQuery('font');
      expect(container.read(settingsSearchProvider), 'font');
      container.read(settingsSearchProvider.notifier).clear();
      expect(container.read(settingsSearchProvider), '');
      expect(container.read(filteredSettingsProvider), isEmpty);
    });
  });

  group('settingsSearchIndexProvider（仅 watch language · M-5）', () {
    test('切换语言时索引重新构建', () async {
      var rebuilds = 0;
      container.listen(
        settingsSearchIndexProvider,
        (_, _) => rebuilds++,
        fireImmediately: true,
      );
      expect(rebuilds, 1); // 初始值通知
      await setLanguage('zh');
      await pumpEventQueue();
      expect(rebuilds, 2);
      await setLanguage('en');
      await pumpEventQueue();
      expect(rebuilds, 3);
    });

    test('修改开关设置（如 darkMode）不会重建索引', () async {
      var rebuilds = 0;
      container.listen(
        settingsSearchIndexProvider,
        (_, _) => rebuilds++,
        fireImmediately: true,
      );
      expect(rebuilds, 1); // 仅有初始值那一次通知
      await container.read(settingsProvider.notifier).setDarkMode(false);
      await pumpEventQueue();
      await container.read(settingsProvider.notifier).setShowKeyOverlay(false);
      await pumpEventQueue();
      expect(rebuilds, 1);
    });

    test('无论当前语言选哪种，索引始终同时持有中英两套标签（M-2）', () async {
      // 'system'（测试环境系统语言为 en）下也能解析出两套语言文案
      final systemIndex = container.read(settingsSearchIndexProvider);
      expect(
        systemIndex.items.length,
        45,
      ); // Display13+Behavior13+Connection16+About3
      expect(systemIndex.current, isNotNull);
      expect(systemIndex.other, isNotNull);

      await setLanguage('zh');
      final zhIndex2 = container.read(settingsSearchIndexProvider);
      expect(zhIndex2.items.length, 45);
      expect(zhIndex2.other, isNotNull); // en 也并列

      await setLanguage('en');
      final enIndex = container.read(settingsSearchIndexProvider);
      expect(enIndex.items.length, 45);
      expect(enIndex.other, isNotNull); // zh 也并列
    });

    test('选择 zh 时 current=zh、other=en，且能用中文标签搜到', () async {
      await setLanguage('zh');
      final zhIndex = container.read(settingsSearchIndexProvider);
      expect(zhIndex.current.settingsLanguage, '语言');
      expect(zhIndex.other.settingsLanguage, 'Language');

      await setQuery('字体');
      expect(hitIds(), contains('fontSize'));
      expect(hitIds(), contains('fontFamily'));
    });

    test('system 且系统语言为 fr 时：current=en / other=zh（保留中文标签搜索）', () {
      final locales = settingsSearchLocales('system', 'fr');
      expect(locales.current.settingsLanguage, 'Language');
      expect(locales.other.settingsLanguage, '语言');
    });

    test('system 且系统语言为 zh 时：current=zh、other=en', () {
      final locales = settingsSearchLocales('system', 'zh');
      expect(locales.current.settingsLanguage, '语言');
      expect(locales.other.settingsLanguage, 'Language');
    });
  });

  group('文案匹配规则（大小写、标题/说明、分类名、值标签）', () {
    test('大小写无关 contains：用 "FONT" 能搜到 font 相关项', () async {
      await setQuery('FONT');
      final ids = hitIds();
      expect(ids, contains('fontSize'));
      expect(ids, contains('fontFamily'));
      expect(ids, contains('minFontSize'));
    });

    test('标题匹配：普通标题关键词可命中', () async {
      await setQuery('adjust');
      expect(hitIds(), contains('adjustMode'));
    });

    test('标题匹配：用 "caret" 命中 experimentalHerdrCaretPosition', () async {
      await setQuery('caret');
      expect(hitIds(), contains('experimentalHerdrCaretPosition'));
    });

    test('标题匹配：用 "hyperlink" 命中 experimentalHerdrHyperlinks', () async {
      await setQuery('hyperlink');
      expect(hitIds(), contains('experimentalHerdrHyperlinks'));
    });

    test('分类名匹配：用 "Behavior" 命中该分类下全部条目', () async {
      await setQuery('behavior');
      final ids = hitIds();
      expect(ids.length, 13); // Behavior 分类共 3 个分组加 1 个扁平项合计 13 项
      expect(ids, contains('customButtons'));
      expect(ids, contains('invertPaneNavigation'));
    });

    test('值标签匹配：用 "auto fit" 命中 adjustMode', () async {
      await setQuery('auto fit');
      expect(hitIds(), contains('adjustMode'));
    });

    test('值标签匹配：用 "120" 命中 maxRefreshRate', () async {
      await setQuery('120');
      expect(hitIds(), contains('maxRefreshRate'));
    });

    test('值标签匹配：用 "jpeg" 命中 imageOutputFormat', () async {
      await setQuery('jpeg');
      expect(hitIds(), contains('imageOutputFormat'));
    });

    test(
      '值标签匹配：用 "above keyboard" 命中 overlayPosition（开关控制项 · DR-10）',
      () async {
        await setQuery('above keyboard');
        expect(hitIds(), contains('overlayPosition'));
      },
    );

    test('受开关控制项（Overlay Position）在 showKeyOverlay=false 时也可被搜索', () async {
      await container.read(settingsProvider.notifier).setShowKeyOverlay(false);
      await setQuery('overlay');
      expect(hitIds(), contains('overlayPosition'));
      expect(hitIds(), contains('keyOverlay'));
    });
  });

  group('跨语言匹配（中英双标签对照）', () {
    test('zh 界面下用 "font" 可命中（en 标签匹配）', () async {
      await setLanguage('zh');
      await setQuery('font');
      expect(hitIds(), contains('fontSize'));
    });

    test('en 界面下用「字体」可命中（zh 标签匹配）', () async {
      await setLanguage('en');
      await setQuery('字体');
      expect(hitIds(), contains('fontSize'));
    });

    test('"ssh" 在 zh 界面下也可命中 clearHostKeys', () async {
      await setLanguage('zh');
      await setQuery('ssh');
      expect(hitIds(), contains('clearHostKeys'));
    });

    test(
      'zh 界面下用 "caret" 可命中 experimentalHerdrCaretPosition（en 标签匹配）',
      () async {
        await setLanguage('zh');
        await setQuery('caret');
        expect(hitIds(), contains('experimentalHerdrCaretPosition'));
      },
    );

    test('en 界面下用「实验」可命中 experimentalHerdrCaretPosition（zh 标签匹配）', () async {
      await setLanguage('en');
      await setQuery('实验');
      expect(hitIds(), contains('experimentalHerdrCaretPosition'));
    });

    test(
      'zh 界面下用 "hyperlink" 可命中 experimentalHerdrHyperlinks（en 标签匹配）',
      () async {
        await setLanguage('zh');
        await setQuery('hyperlink');
        expect(hitIds(), contains('experimentalHerdrHyperlinks'));
      },
    );

    test('en 界面下用「超链接」可命中 experimentalHerdrHyperlinks（zh 标签匹配）', () async {
      await setLanguage('en');
      await setQuery('超链接');
      expect(hitIds(), contains('experimentalHerdrHyperlinks'));
    });

    test("'system'（测试环境语言为 en）下中英两种标签都能命中（M-2）", () async {
      await setQuery('font');
      expect(hitIds(), contains('fontSize')); // en
      await setQuery('字体');
      expect(hitIds(), contains('fontSize')); // zh
    });
  });

  group('排序规则（当前语言优先、分类顺序、order 顺序）', () {
    test('英文界面下：当前语言命中的结果排在前面', () async {
      await setLanguage('en');
      await setQuery('th');
      final hits = container.read(filteredSettingsProvider);
      // 'theme' 命中英文标题属于 current 命中，排在其它非当前语言命中的项之前
      final themeIdx = hits.indexWhere((h) => h.item.id == 'theme');
      if (themeIdx >= 0) {
        expect(
          hits.take(themeIdx + 1).every((h) => h.matchedInCurrentLocale),
          isTrue,
        );
      }
    });

    test('同一查询有多个命中时按分类顺序、再按 order 升序排列', () async {
      await setQuery('font');
      final hits = container.read(filteredSettingsProvider);
      final ordering = hits.map((h) => h.item.category.index).toList();
      // 顺序非递减（先按分类序，同分类内按 order 升序）
      for (var i = 1; i < ordering.length; i++) {
        expect(
          ordering[i] >= ordering[i - 1],
          isTrue,
          reason: '应按分类顺序排列（${hits[i - 1].item.id} → ${hits[i].item.id}）',
        );
      }
      // 同一分类内 order 必须升序
      for (final group in hits.groupBy((h) => h.item.category)) {
        final orders = group.map((h) => h.item.orderInCategory).toList();
        expect(orders, List.of(orders)..sort(), reason: '同分类内 order 升序');
      }
    });
  });

  group('experimentalHerdrHyperlinks 的文案（明确写出两点副作用）', () {
    // 校验文案与最终定稿完全一致。
    // 两点副作用：(1) 电脑端 herdr 显示会短暂滚动；(2) 特定版本下另一客户端可能被断开。
    const enTitle = 'Experimental: Herdr hyperlinks';
    const enDescription =
        'Experimental. Herdr connections only, best-effort (falls back to '
        'plain text without links on failure). Installs a small helper '
        'client on the SSH host. In scroll mode, the Herdr display on the '
        'PC scrolls briefly while links are fetched. With Herdr '
        'v0.7.5/v0.8.2, another client directly attached to the same pane '
        'may be disconnected.';
    const zhTitle = '实验功能：Herdr 超链接';
    const zhDescription =
        '实验功能。仅限 Herdr 连接，尽力而为（失败时退回不带链接的纯文本）。'
        '会在 SSH 主机上安装一个小的辅助客户端。在滚动模式下，获取链接时 '
        'PC 上的 Herdr 显示会短暂滚动。使用 Herdr v0.7.5/v0.8.2 时，'
        '直接挂载到同一窗格的另一个客户端可能会被断开。';

    test('英文标题与说明文案与定稿一字不差', () {
      final l10n = l10nForLanguage('en');
      expect(l10n.settingsExperimentalHerdrHyperlinksTitle, enTitle);
      expect(
        l10n.settingsExperimentalHerdrHyperlinksDescription,
        enDescription,
      );
      // 说明文字包含这两点副作用提示
      expect(enDescription, contains('the Herdr display on the PC scrolls'));
      expect(
        enDescription,
        contains('another client directly attached to the same pane'),
      );
    });

    test('zh 的标题与说明文案与定稿一致', () {
      final l10n = l10nForLanguage('zh');
      expect(l10n.settingsExperimentalHerdrHyperlinksTitle, zhTitle);
      expect(
        l10n.settingsExperimentalHerdrHyperlinksDescription,
        zhDescription,
      );
      expect(zhDescription, contains('PC 上的 Herdr 显示会短暂滚动'));
      expect(zhDescription, contains('另一个客户端可能会被断开'));
    });
  });

  group('搜索覆盖完整性（全部 45 个条目）', () {
    test('全部 45 项都在 descriptor 列表中，且所属分类与 order 组合唯一', () {
      final index = container.read(settingsSearchIndexProvider);
      final ids = index.items.map((e) => e.id).toList();
      expect(ids.toSet().length, 45);
      expect(
        ids,
        containsAll([
          'openLinksDirectly',
          'experimentalHerdrHyperlinks',
          'background-mobile',
          'background-wifi',
          'background-unknown',
        ]),
      );
      // 分类内 order 唯一（0..n-1 无重复）
      for (final category in SettingsCategory.values) {
        final perCategory =
            index.items.where((e) => e.category == category).toList()
              ..sort((a, b) => a.orderInCategory.compareTo(b.orderInCategory));
        final orders = perCategory.map((e) => e.orderInCategory).toList();
        expect(orders, List.generate(orders.length, (i) => i));
      }
      expect(
        index.items.where((e) => e.category == SettingsCategory.display).length,
        13,
      );
      expect(
        index.items
            .where((e) => e.category == SettingsCategory.behavior)
            .length,
        13,
      );
      expect(
        index.items
            .where((e) => e.category == SettingsCategory.connection)
            .length,
        16,
      );
      expect(
        index.items.where((e) => e.category == SettingsCategory.about).length,
        3,
      );
    });
  });
}

extension _GroupBy<T> on Iterable<T> {
  Iterable<List<T>> groupBy(SettingsCategory Function(T) keyOf) sync* {
    final groups = <SettingsCategory, List<T>>{};
    for (final e in this) {
      groups.putIfAbsent(keyOf(e), () => []).add(e);
    }
    yield* groups.values;
  }
}
