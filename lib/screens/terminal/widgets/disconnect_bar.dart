import 'package:flutter/material.dart';

import '../../../theme/design_colors.dart';

/// 显示断连/重连/错误状态的 2px 红色细条，位于头部正下方。
///
/// 不可点击（仅作状态展示）。手动重连有两个入口：右上角指示器
/// 的「重试」按钮与通信错误面板的「立即重连」按钮。
class DisconnectBar extends StatelessWidget {
  const DisconnectBar({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(height: 2, color: DesignColors.error);
  }
}
