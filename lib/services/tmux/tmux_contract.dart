// inventory: TMUX-CONTRACT-000
/// tmux 完全契約
///
/// 抽象封装对 Tmux 服务器全部操作的接口。
/// 命令构造与解析走 [TmuxFacade]，传输走 [TmuxCommandExecutor]。
library;

import 'dart:async';

import '../connection_error.dart';
import 'commands/layout.dart';
import 'tmux_command_executor.dart';
import 'tmux_delimiters.dart';
import 'tmux_models.dart';
import 'tmux_version.dart';

// inventory: TMUX-CONTRACT-EXC-001
/// tmux 命令执行失败时抛出的异常。
///
/// 因为旧实现中 tmux 操作失败抛的是 `SshConnectionError`，
/// 为兼容旧代码继承 `SshConnectionError`，使原有 `on SshConnectionError catch`
/// 也能捕获到本异常。字符串输出格式保持 `SshConnectionError: <message>`。
class TmuxCommandException extends SshConnectionError {
  // inventory: TMUX-CONTRACT-EXC-002
  TmuxCommandException(super.message, [super.cause]);
}

// inventory: TMUX-CONTRACT-EXC-003
/// tmux 命令成功但输出解析不出任何记录时抛出的异常。
///
/// 分隔符在传输中丢失的输出（例如 tmux 向非 UTF-8 客户端返回
/// `_` 替换等）会保持退出码 0 并解析为空列表，导致误报「会话
/// 被误判为「没有任何会话」。继承自 `TmuxCommandException` 以便原有 `on TmuxCommandException`
/// 以便被原有失败类 catch 捕获，继承自连接异常基类。
class TmuxOutputParseException extends TmuxCommandException {
  // inventory: TMUX-CONTRACT-EXC-004
  TmuxOutputParseException(super.message, [super.cause]);
}

// inventory: TMUX-CONTRACT-001
abstract interface class TmuxContract {
  // inventory: TMUX-CONTRACT-PARSE-001
  /// [delimiters] 需指定生成 [output] 时传给命令的分隔符。
  /// 每次调用都会新构造，因此不设默认值。
  List<TmuxSession> parseSessions(String output, TmuxDelimiters delimiters);
  // inventory: TMUX-CONTRACT-PARSE-002
  List<TmuxSession> parseFullTree(String output, TmuxDelimiters delimiters);
  // inventory: TMUX-CONTRACT-PARSE-003
  TmuxPaneContent parsePaneContent(
    String output, {
    int? width,
    int? height,
    bool stripTrailingEmptyLines = true,
  });
  // inventory: TMUX-CONTRACT-PARSE-004
  String stripAnsiCodes(String text);

  // inventory: TMUX-CONTRACT-VER-001
  Future<TmuxVersionInfo?> getVersion(TmuxCommandExecutor executor);
  // inventory: TMUX-CONTRACT-SES-001
  Future<bool> hasSession(TmuxCommandExecutor executor, String sessionName);
  // inventory: TMUX-CONTRACT-SES-002
  Future<List<TmuxSession>> listSessions(TmuxCommandExecutor executor);
  // inventory: TMUX-CONTRACT-SES-003
  Future<List<TmuxSession>> listAllPanes(TmuxCommandExecutor executor);
  // inventory: TMUX-CONTRACT-SRV-001
  Future<void> startServer(TmuxCommandExecutor executor);

  // inventory: TMUX-CONTRACT-SES-004
  Future<void> createSession(
    TmuxCommandExecutor executor, {
    required String name,
    String? windowName,
    String? startDirectory,
    bool detached = true,
  });
  // inventory: TMUX-CONTRACT-SES-005
  Future<void> attachSession(TmuxCommandExecutor executor, String sessionName);
  // inventory: TMUX-CONTRACT-SES-006
  Future<void> killSession(TmuxCommandExecutor executor, String sessionName);
  // inventory: TMUX-CONTRACT-SES-007
  Future<void> renameSession(
    TmuxCommandExecutor executor,
    String oldName,
    String newName,
  );

  // inventory: TMUX-CONTRACT-WIN-001
  Future<List<TmuxWindow>> listWindows(
    TmuxCommandExecutor executor,
    String sessionName,
  );
  // inventory: TMUX-CONTRACT-WIN-002
  Future<void> createWindow(
    TmuxCommandExecutor executor, {
    required String sessionName,
    String? windowName,
    String? startDirectory,
    bool background = false,
  });
  // inventory: TMUX-CONTRACT-WIN-003
  Future<void> selectWindow(
    TmuxCommandExecutor executor,
    String sessionName,
    int windowIndex,
  );
  // inventory: TMUX-CONTRACT-WIN-004
  Future<void> killWindow(
    TmuxCommandExecutor executor,
    String sessionName,
    int windowIndex,
  );
  // inventory: TMUX-CONTRACT-WIN-005
  Future<void> renameWindow(
    TmuxCommandExecutor executor,
    String sessionName,
    int windowIndex,
    String newName,
  );

  // inventory: TMUX-CONTRACT-PANE-001
  Future<List<TmuxPane>> listPanes(
    TmuxCommandExecutor executor,
    String sessionName,
    int windowIndex,
  );
  // inventory: TMUX-CONTRACT-PANE-002
  Future<void> selectPane(
    TmuxCommandExecutor executor,
    String paneId, {
    String? previousPaneId,
  });
  // inventory: TMUX-CONTRACT-PANE-003
  Future<void> splitPane(
    TmuxCommandExecutor executor, {
    required String target,
    required SplitDirection direction,
    String? startDirectory,
    int? percentage,
  });
  // inventory: TMUX-CONTRACT-PANE-004
  Future<void> killPane(TmuxCommandExecutor executor, String paneId);

  // inventory: TMUX-CONTRACT-IN-001
  Future<void> sendKeys(
    TmuxCommandExecutor executor,
    String target,
    String keys, {
    bool literal = false,
  });
  // inventory: TMUX-CONTRACT-IN-002
  Future<void> sendKeysNoWait(
    TmuxCommandExecutor executor,
    String target,
    String keys, {
    bool literal = false,
  });
  // inventory: TMUX-CONTRACT-IN-003
  Future<void> sendFocusIn(TmuxCommandExecutor executor, String paneId);
  // inventory: TMUX-CONTRACT-IN-004
  Future<void> sendFocusOut(TmuxCommandExecutor executor, String paneId);
  // inventory: TMUX-CONTRACT-IN-005
  Future<void> enterCopyModeNoWait(TmuxCommandExecutor executor, String target);
  // inventory: TMUX-CONTRACT-IN-006
  Future<void> cancelCopyModeNoWait(
    TmuxCommandExecutor executor,
    String target,
  );

  // inventory: TMUX-CONTRACT-PASTE-001
  Future<void> pasteText(
    TmuxCommandExecutor executor, {
    required String target,
    required String text,
    bool execute = true,
  });
  // inventory: TMUX-CONTRACT-PASTE-002
  Future<void> sendBracketedPaste(
    TmuxCommandExecutor executor, {
    required String paneId,
    required String path,
    bool autoEnter = false,
    bool bracketedPaste = true,
  });

  // inventory: TMUX-CONTRACT-CONTENT-001
  Future<TmuxPaneSnapshot> pollPane(
    TmuxCommandExecutor executor, {
    required String target,
    int historyLines = -120,
  });
  // inventory: TMUX-CONTRACT-CONTENT-002
  Future<TmuxPaneContent> capturePane(
    TmuxCommandExecutor executor, {
    required String target,
    int? startLine,
    int? endLine,
    bool escapeSequences = true,
  });

  // inventory: TMUX-CONTRACT-HIST-001
  Future<void> setHistoryLimit(
    TmuxCommandExecutor executor,
    int lines, {
    required String target,
  });

  // inventory: TMUX-CONTRACT-RESIZE-001
  Future<void> resizeWindow(
    TmuxCommandExecutor executor,
    String target, {
    int? cols,
    int? rows,
  });
  // inventory: TMUX-CONTRACT-RESIZE-002
  Future<void> resizePane(
    TmuxCommandExecutor executor,
    String paneId, {
    int? cols,
    int? rows,
  });
  // inventory: TMUX-CONTRACT-RESIZE-003
  Future<void> autoResizeWindow(TmuxCommandExecutor executor, String target);
  // inventory: TMUX-CONTRACT-LAYOUT-001
  Future<void> selectLayout(
    TmuxCommandExecutor executor,
    String target,
    TmuxLayout layout,
  );

  // inventory: TMUX-CONTRACT-LIFE-001
  Future<void> setWindowRestoreTrap(
    TmuxCommandExecutor executor,
    List<String> targets,
  );
  // inventory: TMUX-CONTRACT-LIFE-002
  Future<void> clearWindowRestoreTrap(TmuxCommandExecutor executor);
  // inventory: TMUX-CONTRACT-LIFE-003
  Future<void> restoreWindows(
    TmuxCommandExecutor executor,
    List<String> targets,
  );
}
