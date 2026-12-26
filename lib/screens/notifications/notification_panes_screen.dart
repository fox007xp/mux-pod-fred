/// 为通知 pane 列表页面提供公开接口的 thin re-export 垫片。
///
/// 因职责拆分（P3 基于职责的重构），实现本体已下移到子目录：
/// - `panes/notification_panes_view.dart`：页面 root + 唯一状态持有者
/// - `panes/alert_pane_card.dart`：告警 pane 卡片的展示
/// - `panes/alert_flag_style.dart`：TmuxWindowFlag → 外观 的纯函数
library;

export 'panes/notification_panes_view.dart' show NotificationPanesScreen;
