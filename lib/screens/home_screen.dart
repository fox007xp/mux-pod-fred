/// 提供首页（带 Bottom Navigation）公开接口的 thin re-export 垫片。
///
/// 因职责拆分（P3 基于职责的重新设计），实现本体已移到下层目录：
/// - `home/home_screen.dart`：5 个 tab 的 IndexedStack 组合路由（画面本体）
/// - `home/widgets/home_bottom_nav_bar.dart`：底部导航栏
/// - `../navigation/current_tab_provider.dart`：tab 状态（中立模块）
///
/// tab 状态已移到中立模块。为防止画面之间相互循环引用，
/// 需要 tab 状态的画面（connections / keys / settings 等）不要从本文件
/// 引入，而应直接 import 中立模块。
library;

export '../navigation/current_tab_provider.dart';
export 'home/home_screen.dart' show HomeScreen;
