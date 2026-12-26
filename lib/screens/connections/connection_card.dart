import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../l10n/l10n_ext.dart';
import '../../providers/active_session_provider.dart'
    show ActiveSession, activeSessionsProvider;
import '../../providers/connection_provider.dart' show Connection;
import '../../providers/key_provider.dart' show isKeyDamaged, keysProvider;
import '../../providers/settings_provider.dart' show settingsProvider;
import '../../providers/ssh_provider.dart' show sshProvider;
import '../../services/backend/backend_type.dart' show BackendType;
import '../../services/backend/domain/multiplexer_backend.dart'
    show MultiplexerBackendKind;
import '../../services/backend/domain/multiplexer_session.dart'
    show MultiplexerSession;
import '../../services/connection_error.dart'
    show SshHostKeyChangedError, readableErrorText;
import '../../services/herdr/herdr_models.dart' show HerdrSnapshot;
import '../../services/herdr/herdr_to_domain.dart';
import '../../services/ssh/ssh_client.dart' show SshClient, SshConnectionState;
import '../../services/tmux/tmux_models.dart' show TmuxSession;
import '../../services/tmux/tmux_to_domain.dart';
import '../../theme/design_colors.dart';

import 'connection_card_header.dart' show CardHeader;
import 'connection_new_session_dialog.dart' show NewSessionDialog;
import 'connection_session_operations.dart' show ConnectionSessionOperations;
import 'connection_sessions_panel.dart' show ExpandedSessionsPanel;
import '../settings/category_detail_screen.dart';
import '../settings/settings_category.dart';

/// 连接卡片（可展开，展示 tmux 会话 / herdr workspace）。
///
/// P3 拆分：由私有 `_ConnectionCard` 直接提升为公开类
/// （供功能内部使用，随拆分公开）。
class ConnectionCard extends ConsumerStatefulWidget {
  final Connection connection;
  final Future<SshClient> Function(Connection connection)? sshClientFactory;
  final void Function(String? sessionName, {String? sessionId}) onConnect;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  const ConnectionCard({
    super.key,
    required this.connection,
    this.sshClientFactory,
    required this.onConnect,
    required this.onEdit,
    required this.onDelete,
  });

  @override
  ConsumerState<ConnectionCard> createState() => ConnectionCardState();
}

class ConnectionCardState extends ConsumerState<ConnectionCard> {
  /// 会话操作协调对象（不依赖 ref，通过返回值接收结果）。
  final ConnectionSessionOperations _operations = ConnectionSessionOperations();

  bool _isExpanded = false;
  bool _isLoadingSessions = false;
  bool _writingToProvider = false;
  List<TmuxSession> _sessions = [];
  String? _sessionError;
  bool _hostKeyError = false;

  /// herdr 连接快照（T16/Q-05：用于 workspace 列表展示及 mutation 后同步）。
  HerdrSnapshot? _herdrSnapshot;

  @override
  Widget build(BuildContext context) {
    // 展开状态下，该连接已知活跃会话的组成变化时（例如进入终端连接会话后返回列表），
    // 自动重拉一次会话，避免面板残留旧的 _sessionError 而与卡片头绿灯在线状态矛盾。
    // 只按会话签名串比较而非对象引用：_fetchSessions 成功后会回写 activeSessionsProvider，
    // 签名不变时 select 不触发，杜绝「拉取→回写→再拉取」死循环。
    ref.listen<String>(
      activeSessionsProvider.select(
        (s) =>
            _sessionSignature(s.getSessionsForConnection(widget.connection.id)),
      ),
      (previous, next) {
        if (_writingToProvider || previous == next) return;
        _scheduleSyncFetch();
      },
    );

    // 主 SSH 连接建立/恢复（例如终端里重连了本地已有历史缓存的同名会话，
    // 此时 activeSessions 签名不变）时，同步一次展开面板以清掉旧的错误状态。
    // 卡片拉会话使用自身独立 client，不会改变全局 sshProvider 的 connectionState，无自触发循环。
    ref.listen<SshConnectionState>(
      sshProvider.select((s) => s.connectionState),
      (previous, next) {
        if (_writingToProvider ||
            previous == next ||
            next != SshConnectionState.connected) {
          return;
        }
        _scheduleSyncFetch();
      },
    );

    final isDark = Theme.of(context).brightness == Brightness.dark;
    // 从活跃会话中获取该连接的会话信息
    final activeSessionsState = ref.watch(activeSessionsProvider);
    final activeSessions = activeSessionsState.getSessionsForConnection(
      widget.connection.id,
    );
    final hasActiveSessions = activeSessions.isNotEmpty;

    // 是否引用了损坏密钥（无法读取出私钥的密钥）的连接
    final keysState = ref.watch(keysProvider);
    final hasDamagedKey = isKeyDamaged(keysState, widget.connection.keyId);

    // 判断连接状态（是否有活跃会话、是否有 lastConnectedAt）
    final isConnected =
        hasActiveSessions || widget.connection.lastConnectedAt != null;
    final statusColor = hasActiveSessions
        ? DesignColors.success
        : (isConnected
              ? Colors.orange
              : (isDark
                    ? DesignColors.textMuted
                    : DesignColors.textMutedLight));

    return Container(
      decoration: BoxDecoration(
        color: isDark ? DesignColors.surfaceDark : DesignColors.surfaceLight,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? DesignColors.borderDark : DesignColors.borderLight,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.1),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        children: [
          // Card Header
          CardHeader(
            connection: widget.connection,
            isExpanded: _isExpanded,
            hasActiveSessions: hasActiveSessions,
            statusColor: statusColor,
            hasDamagedKey: hasDamagedKey,
            onTap: _toggleExpand,
          ),
          // Expanded Content - Sessions List
          if (_isExpanded) _buildExpandedContent(activeSessions),
        ],
      ),
    );
  }

  /// 连接的后端类型（供展示层按后端分支处理）。
  MultiplexerBackendKind get _backendKind {
    return switch (widget.connection.multiplexer.backend) {
      BackendType.tmux => MultiplexerBackendKind.tmux,
      BackendType.herdr => MultiplexerBackendKind.herdr,
    };
  }

  void _toggleExpand() {
    setState(() {
      _isExpanded = !_isExpanded;
    });
    // 每次展开时重新拉取最新的会话/快照
    // （避免继续展示本地缓存的旧错误或旧列表）。
    if (!_isExpanded || _isLoadingSessions) return;
    _fetchSessions();
  }

  void _scheduleSyncFetch() {
    if (!_isExpanded || _isLoadingSessions) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          _writingToProvider ||
          !_isExpanded ||
          _isLoadingSessions) {
        return;
      }
      _fetchSessions();
    });
  }

  /// 回写活跃会话 provider 时标记为「卡片自身写入」，
  /// 让上面的 ref.listen 忽略本次同步通知，避免多发一次冗余 SSH 拉取。
  void _writeActiveSessions({
    required String connectionId,
    required String connectionName,
    required String host,
    required List<MultiplexerSession> sessions,
    MultiplexerBackendKind backend = MultiplexerBackendKind.tmux,
  }) {
    final prev = _writingToProvider;
    _writingToProvider = true;
    try {
      ref
          .read(activeSessionsProvider.notifier)
          .updateSessionsFromDomain(
            connectionId: connectionId,
            connectionName: connectionName,
            host: host,
            sessions: sessions,
            backend: backend,
          );
    } finally {
      _writingToProvider = prev;
    }
  }

  static String _sessionSignature(List<ActiveSession> sessions) {
    final entries = [
      for (final s in sessions)
        '${s.sessionId ?? s.sessionName}:${s.windowCount}',
    ]..sort();
    return entries.join('|');
  }

  /// 拉取会话列表并同步到本地状态与 provider。
  ///
  /// 连接（[ConnectionSessionOperations.connect]）在调用时发起，
  /// 返回值（snapshot / raw sessions）由本 State 接收后
  /// `updateSessionsFromDomain`（operations 不依赖 ref）。
  Future<void> _fetchSessions() async {
    setState(() {
      _isLoadingSessions = true;
      _sessionError = null;
      _hostKeyError = false;
    });

    SshClient? client;
    try {
      client = await _operations.connect(
        connection: widget.connection,
        factory: widget.sshClientFactory,
        l10n: context.l10n,
        // 路径②的 keepalive 覆盖值（连接单独设置 > 全局设置 · 🤝3）。
        globalKeepAliveTimeoutSeconds: ref
            .read(settingsProvider)
            .keepAliveTimeoutSeconds,
      );
      if (_backendKind == MultiplexerBackendKind.herdr) {
        // herdr：获取快照并转换为通用 domain 模型。
        final snapshot = await _operations.fetchHerdrSnapshot(client);
        if (!mounted) return;
        setState(() {
          _herdrSnapshot = snapshot;
          _isLoadingSessions = false;
        });
        // 同时通过通用 domain 接口同步到活跃会话。
        _writeActiveSessions(
          connectionId: widget.connection.id,
          connectionName: widget.connection.name,
          host: widget.connection.host,
          sessions: snapshot.toDomainSessions(),
          backend: MultiplexerBackendKind.herdr,
        );
      } else {
        await _reloadSessions(client);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSessions = false;
        _sessionError = readableErrorText(e) ?? e.toString();
        _hostKeyError = e is SshHostKeyChangedError;
      });
    } finally {
      await client?.disconnect();
    }
  }

  /// 用已连接客户端拉取会话列表，并同步到状态与 provider。
  Future<void> _reloadSessions(SshClient client) async {
    final sessions = await _operations.fetchTmuxSessions(client);
    if (!mounted) return;
    setState(() {
      _sessions = sessions;
      _isLoadingSessions = false;
    });
    _writeActiveSessions(
      connectionId: widget.connection.id,
      connectionName: widget.connection.name,
      host: widget.connection.host,
      sessions: sessions.map((s) => s.toDomain()).toList(),
      backend: MultiplexerBackendKind.tmux,
    );
  }

  /// 结束会话 / workspace（带确认对话框）。
  ///
  /// tmux：`kill-session` / herdr：`workspace close`（含级联关闭警告）。
  /// kill 与列表重新拉取在同一连接内完成，减少一次 SSH 往返。
  Future<void> _killSession(MultiplexerSession session) async {
    if (_backendKind == MultiplexerBackendKind.herdr) {
      await _killHerdrWorkspace(session);
      return;
    }

    final sessionName = session.name;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.connKillSessionTitle),
        content: Text(context.l10n.connKillSessionMessage(sessionName)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.connCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: DesignColors.error),
            child: Text(context.l10n.connKill),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isLoadingSessions = true;
      _sessionError = null;
      _hostKeyError = false;
    });

    SshClient? client;
    try {
      client = await _operations.connect(
        connection: widget.connection,
        factory: widget.sshClientFactory,
        l10n: context.l10n,
        // 路径②的 keepalive 覆盖值（连接单独设置 > 全局设置 · 🤝3）。
        globalKeepAliveTimeoutSeconds: ref
            .read(settingsProvider)
            .keepAliveTimeoutSeconds,
      );
      // 在同一连接上直接重拉列表（保持 kill → reload 的 await 顺序）
      final sessions = await _operations.killSessionAndReload(
        client,
        sessionName,
      );
      if (!mounted) return;
      setState(() {
        _sessions = sessions;
        _isLoadingSessions = false;
      });
      _writeActiveSessions(
        connectionId: widget.connection.id,
        connectionName: widget.connection.name,
        host: widget.connection.host,
        sessions: sessions.map((s) => s.toDomain()).toList(),
        backend: MultiplexerBackendKind.tmux,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.connSessionKilled(sessionName))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSessions = false;
        _sessionError = readableErrorText(e) ?? e.toString();
        _hostKeyError = e is SshHostKeyChangedError;
      });
    } finally {
      await client?.disconnect();
    }
  }

  /// 关闭 herdr workspace（Q-05：`herdr workspace close`）。
  ///
  /// workspace 内所有 tab / pane 会被级联关闭，因此先通过确认对话框
  /// 向用户明示后再执行（R2：级联关闭的破坏性）。关闭后的列表通过
  /// 重新拉取快照同步。
  Future<void> _killHerdrWorkspace(MultiplexerSession workspace) async {
    final workspaceId = workspace.id;
    if (workspaceId == null || workspaceId.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.connCannotCloseWorkspace)),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(context.l10n.connCloseWorkspaceTitle),
        content: Text(context.l10n.connCloseWorkspaceMessage(workspace.name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(context.l10n.connCancel),
          ),
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: TextButton.styleFrom(foregroundColor: DesignColors.error),
            child: Text(context.l10n.connClose),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isLoadingSessions = true;
      _sessionError = null;
      _hostKeyError = false;
    });

    SshClient? client;
    try {
      client = await _operations.connect(
        connection: widget.connection,
        factory: widget.sshClientFactory,
        l10n: context.l10n,
        // 路径②的 keepalive 覆盖值（连接单独设置 > 全局设置 · 🤝3）。
        globalKeepAliveTimeoutSeconds: ref
            .read(settingsProvider)
            .keepAliveTimeoutSeconds,
      );
      final snapshot = await _operations.closeWorkspace(client, workspaceId);
      if (!mounted) return;
      setState(() {
        _herdrSnapshot = snapshot;
        _isLoadingSessions = false;
      });
      _writeActiveSessions(
        connectionId: widget.connection.id,
        connectionName: widget.connection.name,
        host: widget.connection.host,
        sessions: snapshot.toDomainSessions(),
        backend: MultiplexerBackendKind.herdr,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.l10n.connWorkspaceClosed(workspace.name)),
          ),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSessions = false;
        _sessionError = readableErrorText(e) ?? e.toString();
        _hostKeyError = e is SshHostKeyChangedError;
      });
    } finally {
      await client?.disconnect();
    }
  }

  /// 主机密钥不一致时的快捷入口：直接跳转到设置「连接与传输」内的
  /// 「清除 SSH 主机密钥」设置项。
  void _openHostKeySettings() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const SettingsCategoryDetailScreen(
          category: SettingsCategory.connection,
          initialItemId: 'clearHostKeys',
        ),
      ),
    );
  }

  Widget _buildExpandedContent(List<ActiveSession> activeSessions) {
    // 统一用通用 domain 模型（MultiplexerSession）展示 tmux / herdr。
    // T16（Q-05）：herdr 同样启用 workspace 操作（新建/结束）。
    final sessions = _backendKind == MultiplexerBackendKind.herdr
        ? (_herdrSnapshot?.toDomainSessions() ?? const <MultiplexerSession>[])
        : _sessions.map((s) => s.toDomain()).toList();

    // tmux / herdr 都优先使用 provider 中最新的窗口数（使终端内
    // 创建/删除窗口后计数器能同步刷新）。
    // 键取 sessionId ?? sessionName（ID 优先），防止同名标签（如 herdr 的
    // "tmp" w3/w4）导致计数串扰。
    final liveWindowCounts = {
      for (final a in activeSessions)
        a.sessionId ?? a.sessionName: a.windowCount,
    };

    return ExpandedSessionsPanel(
      sessions: sessions,
      liveWindowCounts: liveWindowCounts,
      isLoading: _isLoadingSessions,
      sessionError: _sessionError,
      onOpenHostKeySettings: _hostKeyError && _sessionError != null
          ? _openHostKeySettings
          : null,
      backendKind: _backendKind,
      onReload: _fetchSessions,
      onNewSession: _showNewSessionDialog,
      onEdit: widget.onEdit,
      onDelete: widget.onDelete,
      onSessionTap: (sessionName, sessionId) =>
          widget.onConnect(sessionName, sessionId: sessionId),
      onKill: _killSession,
    );
  }

  Future<void> _showNewSessionDialog() async {
    // tmux：会话名 / herdr：workspace 名。按已有名字做重复检查。
    final existingSessionNames = _backendKind == MultiplexerBackendKind.herdr
        ? (_herdrSnapshot?.toDomainSessions() ?? const <MultiplexerSession>[])
              .map((s) => s.name)
              .toList()
        : _sessions.map((s) => s.name).toList();

    final sessionName = await showDialog<String>(
      context: context,
      builder: (context) =>
          NewSessionDialog(existingSessionNames: existingSessionNames),
    );

    if (sessionName == null || sessionName.isEmpty) return;
    if (_backendKind == MultiplexerBackendKind.herdr) {
      // Q-05：herdr 创建 workspace。
      await _createHerdrWorkspace(sessionName);
    } else {
      widget.onConnect(sessionName);
    }
  }

  /// 创建 herdr workspace（Q-05：`herdr workspace create`）。
  ///
  /// 在同一 SSH 连接内完成创建与重新拉取快照，并更新列表与
  /// 活跃会话。
  Future<void> _createHerdrWorkspace(String label) async {
    setState(() {
      _isLoadingSessions = true;
      _sessionError = null;
      _hostKeyError = false;
    });

    SshClient? client;
    try {
      client = await _operations.connect(
        connection: widget.connection,
        factory: widget.sshClientFactory,
        l10n: context.l10n,
        // 路径②的 keepalive 覆盖值（连接单独设置 > 全局设置 · 🤝3）。
        globalKeepAliveTimeoutSeconds: ref
            .read(settingsProvider)
            .keepAliveTimeoutSeconds,
      );
      final snapshot = await _operations.createWorkspace(client, label);
      if (!mounted) return;
      setState(() {
        _herdrSnapshot = snapshot;
        _isLoadingSessions = false;
      });
      _writeActiveSessions(
        connectionId: widget.connection.id,
        connectionName: widget.connection.name,
        host: widget.connection.host,
        sessions: snapshot.toDomainSessions(),
        backend: MultiplexerBackendKind.herdr,
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.l10n.connWorkspaceCreated(label))),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoadingSessions = false;
        _sessionError = readableErrorText(e) ?? e.toString();
        _hostKeyError = e is SshHostKeyChangedError;
      });
    } finally {
      await client?.disconnect();
    }
  }
}
