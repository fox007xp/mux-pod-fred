/// herdr 实验功能测试共用的 [AppSettings]。
library;

import 'package:flutter_muxpod/providers/settings_provider.dart';

/// caret 测试通用配置（实验开关开启，光标显示开启）。
const caretOnSettings = AppSettings(
  keepScreenOn: false,
  experimentalHerdrCaretPositionEnabled: true,
  adjustMode: 'manual',
  fontSize: 14.0,
);

/// 仅开启 hyperlinks 实验开关（caret 默认关闭），用于 status 获取共享门控测试。
const hyperlinksOnSettings = AppSettings(
  keepScreenOn: false,
  experimentalHerdrHyperlinksEnabled: true,
  adjustMode: 'manual',
  fontSize: 14.0,
);

/// caret 与 hyperlinks 两者都开启，用于验证两者同开也只发一次 SSH 请求。
const bothOnSettings = AppSettings(
  keepScreenOn: false,
  experimentalHerdrCaretPositionEnabled: true,
  experimentalHerdrHyperlinksEnabled: true,
  adjustMode: 'manual',
  fontSize: 14.0,
);
