import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'test_helpers.dart';

void main() {
  group('Settings breakpoints', () {
    testWidgets('599 logical width shows the compact category list', (
      tester,
    ) async {
      await buildSettingsApp(tester, size: const Size(599, 844));

      // 只有列表视图: 每个分类各 1 个，详情项不显示
      expect(find.text('Display'), findsOneWidget);
      expect(find.text('Behavior'), findsOneWidget);
      expect(find.text('About'), findsOneWidget);
      expect(find.text('Adjust Mode'), findsNothing);
      // 因为是根路由，没有返回按钮
      expect(find.byType(BackButton), findsNothing);
    });

    testWidgets('600 logical width switches to the two-pane layout', (
      tester,
    ) async {
      await buildSettingsApp(tester, size: const Size(600, 844));

      // 左侧栏 tile + 右栏初始 Display 标题
      expect(find.text('Display'), findsWidgets);
      // 右栏出现 Display 的详情项（列表视图里没有）
      expect(find.text('Adjust Mode'), findsOneWidget);
      // 双栏下同样是根路由，没有返回按钮
      expect(find.byType(BackButton), findsNothing);
    });
  });
}
