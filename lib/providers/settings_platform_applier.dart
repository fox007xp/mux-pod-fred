import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:flutter_displaymode/flutter_displaymode.dart';

/// 把设置值（朝向、刷新率）应用到 OS / 设备。
///
/// 在 binding 未初始化的环境（如测试）或平台不支持时
/// 以 no-op 处理（try/catch、Android 守卫），设置值本身仍然保留。
class SettingsPlatformApplier {
  /// 把画面朝向设置应用到平台
  Future<void> applyOrientation(String value) async {
    const portrait = [DeviceOrientation.portraitUp];
    const landscape = [
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ];
    final List<DeviceOrientation> orientations;
    switch (value) {
      case 'portrait':
        // 只允许 portraitUp: 防止上下颠倒显示（终端 App 不适合倒置 UI）。
        // landscape 允许左右两种握持方向，这里的不对称是有意的。
        orientations = portrait;
      case 'landscape':
        orientations = landscape;
      default:
        orientations = const <DeviceOrientation>[]; // 全部允许
    }
    // 测试等 binding 未初始化的环境下无法使用 platform channel，直接忽略。
    try {
      await SystemChrome.setPreferredOrientations(orientations);
    } catch (_) {
      // no-op: 朝向设置应用失败时，设置值本身仍然保留
    }
  }

  /// 把刷新率上限应用到平台（仅 Android）。
  /// 'auto' 选最高刷新率，指定数值时选「不超过该值的最高」模式。
  /// 在 LTPO/ProMotion 面板或 iOS 上可能无效（最终由系统决定）。
  Future<void> applyRefreshRate(String value) async {
    if (!Platform.isAndroid) {
      return;
    }
    try {
      if (value == 'auto') {
        await FlutterDisplayMode.setHighRefreshRate();
        return;
      }
      final cap = double.tryParse(value);
      if (cap == null) {
        await FlutterDisplayMode.setHighRefreshRate();
        return;
      }
      final modes = await FlutterDisplayMode.supported;
      if (modes.isEmpty) {
        return;
      }
      final active = await FlutterDisplayMode.active;
      bool ok(DisplayMode m) => m.refreshRate > 0 && m.refreshRate <= cap + 0.5;
      // 先在同分辨率下找不超过上限的，没有再从全部模式里找
      var pool = modes
          .where(
            (m) =>
                m.width == active.width && m.height == active.height && ok(m),
          )
          .toList();
      if (pool.isEmpty) {
        pool = modes.where(ok).toList();
      }
      if (pool.isEmpty) {
        return; // 若无低于上限的模式则保持现状
      }
      pool.sort((a, b) => b.refreshRate.compareTo(a.refreshRate));
      await FlutterDisplayMode.setPreferredMode(pool.first);
    } catch (_) {
      // 在无法控制显示模式的设备上忽略
    }
  }
}
