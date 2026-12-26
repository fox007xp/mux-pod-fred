// Repro：Bug 2 渲染延迟异常偏高（同一局域网内 100~4000ms）
//
// 静态代码分析定位的原因（设计上复现依据）：
// - herdr 的所有命令都通过 BackendAdapter.execWithExitCode 执行
//   （ssh_client.dart:925-985）
// - execWithExitCode 每次都通过 `_client!.execute(command)` 打开 SSH 通道并
//   （L943），在 finally 中 `session?.close()` 关闭（L970-971）
// - 此外 `_withExecLock`（L935）将所有命令串行化（L616-628）
// - 而 tmux 使用 execPersistent（复用持久 shell·L891-917），因此
//   无需开关通道，只需 1 个 RTT
// - 实时轮询也串行执行（terminal_screen.dart:1436-1437：上次完成后再
//   再调度下一次），因此 1 次轮询 = 1 次开关通道 + 串行等待
//
// 本测试固定「execWithExitCode 每次开关通道」「并发请求
// 会被串行化」的设计缺陷。真实网络延迟（100~4000ms）
// 取决于网络 RTT 和开关通道开销，
// 需要在真机上实测（参见操作步骤文档）。
@Tags(['repro'])
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_muxpod/services/command/command_request.dart';
import 'package:flutter_muxpod/services/ssh/persistent_shell.dart';
import 'package:flutter_muxpod/services/ssh/ssh_client.dart';

class _FakeSocket implements SSHSocket {
  final _stream = StreamController<Uint8List>();
  final _sink = StreamController<List<int>>();
  bool closed = false;

  @override
  Stream<Uint8List> get stream => _stream.stream;

  @override
  StreamSink<List<int>> get sink => _sink.sink;

  @override
  Future<void> get done => _stream.done;

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _stream.close();
    await _sink.close();
  }

  @override
  void destroy() => unawaited(close());

  @override
  Future<void> flush() async {}
}

/// 在 execWithExitCode 监听时即关闭 stdout/stderr 的 fake 会话。
///
/// 真实 dartssh2 在通道关闭时 stdout 和 stderr 会同时收到 done。
/// 通过在 onListen 中发送数据并 close，使 listen 前调用 close() 也
/// 才开始推送数据（规避 single-subscription StreamController 的限制）。
class _FakeInteractiveSession implements SSHSession {
  late final StreamController<Uint8List> _stdout;
  late final StreamController<Uint8List> _stderr;
  final writes = <Uint8List>[];
  bool closed = false;

  _FakeInteractiveSession({List<int> output = const []}) {
    _stdout = StreamController<Uint8List>(
      onListen: () {
        if (output.isNotEmpty) {
          _stdout.add(Uint8List.fromList(output));
        }
        unawaited(_stdout.close());
      },
    );
    _stderr = StreamController<Uint8List>(
      onListen: () {
        unawaited(_stderr.close());
      },
    );
  }

  @override
  Stream<Uint8List> get stdout => _stdout.stream;

  @override
  Stream<Uint8List> get stderr => _stderr.stream;

  @override
  Future<void> get done => Completer<void>().future;

  @override
  int? get exitCode => 0;

  @override
  SSHSessionExitSignal? get exitSignal => null;

  @override
  void write(Uint8List data) => writes.add(data);

  /// ephemeral exec 经 stdin 传入的命令（不含末尾换行）。
  String get script =>
      utf8.decode(writes.expand((w) => w).toList()).trimRight();

  final _stdin = StreamController<Uint8List>();

  @override
  StreamSink<Uint8List> get stdin => _stdin.sink;

  @override
  void close() {
    closed = true;
    if (!_stdout.isClosed) unawaited(_stdout.close());
    if (!_stderr.isClosed) unawaited(_stderr.close());
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

/// 记录 execute（= 建立通道）次数与 close（= 关闭通道）次数的 fake。
class _CountingRawSshClient implements SSHClient {
  final Completer<void> authentication = Completer<void>();
  final List<String> launchedCommands = [];
  final List<_FakeInteractiveSession> execSessions = [];

  /// 通过 stdin 传入执行的 ephemeral 命令本体。
  List<String> get executedCommands =>
      execSessions.map((s) => s.script).toList();
  final List<_FakeInteractiveSession> openedSessions = [];
  bool closed = false;

  /// 每次 execute 内等待一次的时长（用于验证串行化）。
  Duration executeDelay = Duration.zero;

  /// 当前正在并发执行的 execute 数量（用于检测是否串行）。
  int concurrentExecutes = 0;
  int maxConcurrentExecutes = 0;

  @override
  Future<void> get authenticated => authentication.future;

  @override
  Future<SSHSession> execute(
    String command, {
    SSHPtyConfig? pty,
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) async {
    launchedCommands.add(command);
    concurrentExecutes++;
    if (concurrentExecutes > maxConcurrentExecutes) {
      maxConcurrentExecutes = concurrentExecutes;
    }
    if (executeDelay > Duration.zero) {
      await Future<void>.delayed(executeDelay);
    }
    final session = _FakeInteractiveSession(output: 'ok'.codeUnits);
    openedSessions.add(session);
    execSessions.add(session);
    concurrentExecutes--;
    return session;
  }

  @override
  Future<SSHSession> shell({
    SSHPtyConfig? pty = const SSHPtyConfig(),
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) async {
    final session = _FakeInteractiveSession();
    openedSessions.add(session);
    return session;
  }

  @override
  void close() => closed = true;

  /// 底层传输的 close 在测试中挂起不执行（返回永不完成的 Future）。
  @override
  Future<void> get done => Completer<void>().future;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _NoopPersistentShell extends PersistentShell {
  _NoopPersistentShell(super.client);

  @override
  bool get isStarted => true;

  @override
  Future<void> start() async {}

  @override
  Future<String> exec(String command, {Duration? timeout}) async => 'ok';

  @override
  Future<void> dispose() async {}
}

void main() {
  group('Repro BUG-2：execWithExitCode 每次都开关通道且串行执行', () {
    late _CountingRawSshClient rawClient;
    late SshClient client;

    setUp(() async {
      rawClient = _CountingRawSshClient();
      client = SshClient(
        connectionFactory: (_, _, _, _, onAuthenticated, _) async {
          onAuthenticated();
          rawClient.authentication.complete();
          return (socket: _FakeSocket(), client: rawClient);
        },
        persistentShellFactory: (raw) async => _NoopPersistentShell(raw),
      );
      await client.connect(
        host: 'host',
        port: 22,
        username: 'user',
        options: SshConnectOptions(password: 'pw'),
        lightweight: true, // 跳过 keep-alive 和持久 shell
      );
    });

    tearDown(() => client.disconnect());

    test('调用 2 次 execute(ephemeralOnly) 会发生 2 次 execute（建立通道），'
        '每个会话都会 close（即每次开关通道）', () async {
      await client.execute(
        const CommandRequest(
          command: 'herdr status --json',
          transport: CommandTransportPreference.ephemeralOnly,
          output: CommandOutputRequirement.outputOnly,
        ),
      );
      await client.execute(
        const CommandRequest(
          command: 'herdr api snapshot',
          transport: CommandTransportPreference.ephemeralOnly,
          output: CommandOutputRequirement.outputOnly,
        ),
      );

      expect(rawClient.executedCommands, [
        'herdr status --json',
        'herdr api snapshot',
      ]);
      // 不依赖用户默认登录 shell（如 fish），统一用 bash 执行。
      expect(rawClient.launchedCommands, ['bash -s', 'bash -s']);
      // 每次都调用 execute() 建立 SSH 通道（而 tmux 的 persistent
      // 因为复用通道所以不调用 execute）。
      expect(rawClient.launchedCommands.length, 2);
      // 每个会话都执行了 close（即每次都会关闭通道）。
      expect(
        rawClient.openedSessions.every((s) => s.closed),
        isTrue,
        reason:
            'Bug：ephemeralOnly 每次打开并关闭通道，'
            '每次轮询都会产生通道开关的 RTT 开销',
      );
    });

    test('execute(ephemeralOnly) 串行执行（并发请求同时执行的 execute 也只有 1 个）', () async {
      // 在每次 execute 耗时 50ms 的情况下连续调用 3 次
      rawClient.executeDelay = const Duration(milliseconds: 50);

      final futures = [
        client.execute(
          const CommandRequest(
            command: 'cmd-1',
            transport: CommandTransportPreference.ephemeralOnly,
            output: CommandOutputRequirement.outputOnly,
          ),
        ),
        client.execute(
          const CommandRequest(
            command: 'cmd-2',
            transport: CommandTransportPreference.ephemeralOnly,
            output: CommandOutputRequirement.outputOnly,
          ),
        ),
        client.execute(
          const CommandRequest(
            command: 'cmd-3',
            transport: CommandTransportPreference.ephemeralOnly,
            output: CommandOutputRequirement.outputOnly,
          ),
        ),
      ];
      await Future.wait(futures);

      expect(rawClient.executedCommands, ['cmd-1', 'cmd-2', 'cmd-3']);
      expect(
        rawClient.maxConcurrentExecutes,
        1,
        reason:
            'Bug：由于 _withExecLock 将所有命令串行化，'
            '同时发出 3 条命令也会依次串行执行，'
            '总延迟 = 3 × (开关通道 + RTT + 执行时间)',
      );
    });

    test('lightweight 连接（相当于 herdr）下 persistent 也会打开通道'
        '（因为没有持久 shell 而回退到 ephemeral）', () async {
      // herdr 通过 connectWithoutShell（lightweight: true）连接，因此
      // persistentShell 不存在，persistentPreferred 也会回退到 ephemeral
      // 回退处理（打开新通道）。
      await client.execute(
        const CommandRequest(
          command: 'herdr pane read w1:p1 --source recent',
          transport: CommandTransportPreference.persistentPreferred,
          output: CommandOutputRequirement.outputOnly,
        ),
      );

      expect(
        rawClient.launchedCommands,
        isNotEmpty,
        reason:
            'Bug：lightweight 连接没有持久 shell，'
            '连 persistentPreferred 也每次开关通道。'
            'tmux 在全量连接（有 persistentShell）下复用通道',
      );
      expect(
        rawClient.executedCommands,
        contains('herdr pane read w1:p1 --source recent'),
      );
    });
  });
}
