import 'package:flutter/material.dart';

import '../../../l10n/l10n_ext.dart';
import '../../../services/backend/domain/pane_writer.dart';
import '../../../services/connection_error.dart';
import '../../../services/herdr/herdr_errors.dart';

/// H4: herdr 的 SnackBar 系列 **与 HEAD 完全一致（不做多重抑制）**。
/// 一旦加上 dedup，文案与次数相关的测试（herdr UI、remaining_contracts）就会挂。

/// herdr 用的错误 SnackBar（沿用 tmux 的 `_showErrorSnackBar`）。
///
/// Retry 表示「重试」而不是「重连」（重新解析 / 恢复轮询）。
void herdrShowError(
  BuildContext context,
  String message, {
  required VoidCallback retry,
}) {
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: Colors.red,
      action: SnackBarAction(
        label: context.l10n.termRetry,
        textColor: Colors.white,
        onPressed: retry,
      ),
    ),
  );
}

/// mutation 结果的 SnackBar（纯通知，各分类的文案由调用方组装）。
void herdrShowMutation(BuildContext context, String message) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
}

/// target-not-found 的通知（SnackBar「目标已消失，已重新同步」）。
void herdrShowTargetNotFound(BuildContext context) {
  herdrShowMutation(context, context.l10n.termHerdrTargetLost);
}

/// 不支持的按键（`invalid_key`）的防御性通知。
void herdrShowInvalidKey(BuildContext context) {
  herdrShowMutation(context, context.l10n.termHerdrInvalidKey);
}

/// 无方向 / no-op（soft 失败）的信息通知。
void herdrShowNoop(BuildContext context, PaneOperationNoopException e) {
  final l10n = context.l10n;
  final message = switch (e.reason) {
    'no_neighbor' => l10n.termHerdrNoNeighbor,
    'unchanged' => l10n.termHerdrUnchanged,
    _ => l10n.termHerdrNoopGeneric,
  };
  herdrShowMutation(context, message);
}

/// mutation 失败的分类（S4 分类表）。
///
/// 通知与后续处理在各分类的分支里做（servers 侧的路由由 controller 负责）。
enum HerdrMutationClass {
  /// `pane_not_found` 等 → 通知 + 重新同步
  targetNotFound,

  /// `invalid_key`（防御性，通常不会出现）
  invalidKey,

  /// `no_neighbor` / `changed:false` 的 soft 失败 → 只做信息通知
  noop,

  /// server-down → 停止轮询 + 通知 + 缓存失效
  serverDown,

  /// 连接断开（`SshConnectionError`）→ 自动重连
  sshDisconnected,

  /// 其他通信错误 → 错误 SnackBar
  other,
}

/// 对经由 [PaneWriter] 的 mutation 调用做 try-catch 包装时使用的分类器。
class HerdrMutationErrorClassifier {
  const HerdrMutationErrorClassifier();

  HerdrMutationClass classify(Object e) {
    if (isHerdrTargetNotFound(e)) return HerdrMutationClass.targetNotFound;
    if (isHerdrInvalidKey(e)) return HerdrMutationClass.invalidKey;
    if (e is PaneOperationNoopException) return HerdrMutationClass.noop;
    if (isServerDownException(e)) return HerdrMutationClass.serverDown;
    if (e is SshConnectionError) return HerdrMutationClass.sshDisconnected;
    return HerdrMutationClass.other;
  }
}
