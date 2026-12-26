/// 多路复用后端的通用类型。
///
/// 供显示层区分操作能力（`_can` 分支）等使用。herdr 与 tmux 一样
/// 支持全部变更操作（G6 共识 #3 修订，已发布）。为避免 `bool?`
/// 三态（null/false/true）带来的混乱，定义为非空的三值枚举
/// （A9 / L0-b-14）。
enum MultiplexerBackendKind {
  /// 连接前的初始值（后端尚未确定）。
  ///
  /// 只作为界面本地初始值使用，不做持久化、不写入 JSON
  ///（A7：不改变外部契约，不影响已有连接配置 JSON 及 ActiveSession 的
  /// 序列化格式）。
  unknown,

  /// tmux backend
  tmux,

  /// herdr 后端（支持全部变更操作，已发布）
  herdr,
}
