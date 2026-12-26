/// 连接配置持久化 schema 的版本常量。
///
/// 用于新旧 JSON 格式共存（G6 共识 #4：通过 schema 版本号共存），
/// 同时供 provider 层（`Connection`）和 service 层（`ConnectionMigration`）引用。
/// 若 service 层 import provider 层会形成循环依赖，
/// 因此放在这个不引起依赖方向的独立文件里。
abstract final class ConnectionStorageSchema {
  /// 当前持久化 schema 版本（本应用写入的新格式）。
  ///
  /// 新格式为便于降级兼容，在 tmux 后端下同时附带旧的 `tmuxPath`
  /// 字段。`storageSchemaVersion == current` 的记录视为无需迁移。
  static const int current = 2;

  /// 旧 JSON（无 schemaVersion 字段、使用 tmuxPath 格式）的版本号。
  static const int legacy = 1;
}
