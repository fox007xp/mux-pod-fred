// inventory: CONN-ERR-000
// inventory: SSH-001
/// Transport-neutral connection error shared by SSH and other backends.
library;

import 'ssh/ssh_authentication_error.dart';

// inventory: CONN-ERR-001
/// Base exception for connection/transport failures.
///
/// Historically named `SshConnectionError` for backward compatibility; it is
/// used by both SSH concrete layer and tmux contract layer.
class SshConnectionError implements Exception {
  // inventory: CONN-ERR-002
  // inventory: LEGACY-0125
  final String message;
  // inventory: CONN-ERR-003
  // inventory: LEGACY-0126
  final Object? cause;

  SshConnectionError(this.message, [this.cause]);

  @override
  // inventory: CONN-ERR-004
  // inventory: LEGACY-0127
  String toString() =>
      'SshConnectionError: $message${cause != null ? ' ($cause)' : ''}';
}

/// SSH server host key differs from the saved fingerprint.
///
/// Extends [SshConnectionError] so existing catch clauses and
/// [readableErrorText] behave identically, while UI can offer a direct
/// shortcut to Settings → Connection & Transfer → Clear SSH Host Keys
/// without matching localized strings.
class SshHostKeyChangedError extends SshConnectionError {
  SshHostKeyChangedError(super.message, [super.cause]);
}

/// 把异常转成给用户看的文本。
///
/// 已知类型（[SshConnectionError] 及其派生、[SshAuthenticationError]）直接取
/// `message`；其他类型取 `toString()`，并去掉 Dart 默认加在开头的类名标签
/// （`Exception: `、`_Exception: `、`FooException: `、`Bad state: ` 之类）。
/// 取不到可读文本（空消息、只有类名）时返回 null，由调用处回退。
String? readableErrorText(Object error) {
  switch (error) {
    case SshConnectionError(:final message):
    case SshAuthenticationError(:final message):
      return _nonBlank(message);
  }
  final text = error.toString().trim().replaceFirst(_leadingLabel, '').trim();
  return text.isEmpty ? null : text;
}

/// Dart 默认 `toString()` 加在开头的类名标签。
final RegExp _leadingLabel = RegExp(
  r'^(?:'
  // 类名（`Exception` / `_Exception` / `FooException` / `FooError`）
  r'_?(?:[A-Z][A-Za-z0-9_]*)?(?:Exception|Error)'
  // `TimeoutException after 0:00:10.000000`
  r'(?:\s+after\s+[\d:.]+)?'
  // `StateError` 的固定开头
  r'|Bad state'
  r')(?::\s*|$)',
);

String? _nonBlank(String text) {
  final trimmed = text.trim();
  return trimmed.isEmpty ? null : trimmed;
}
