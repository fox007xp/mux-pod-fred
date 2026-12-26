import 'package:flutter_muxpod/services/connection_error.dart';
import 'package:flutter_muxpod/services/herdr/herdr_commands.dart';
import 'package:flutter_muxpod/services/herdr/herdr_errors.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('isServerDownException (A1 3 个条件)', () {
    test('条件1: 是 HerdrServerNotRunningException 时为 true', () {
      expect(isServerDownException(HerdrServerNotRunningException()), isTrue);
    });

    test('条件2a: errorCode 属于 server 未运行类时为 true', () {
      final e = HerdrCommandException(
        'herdr command failed',
        errorCode: 'server_not_running',
      );
      expect(isServerDownException(e), isTrue);

      final refused = HerdrCommandException(
        'boom',
        errorCode: 'connection_refused',
      );
      expect(isServerDownException(refused), isTrue);

      final socket = HerdrCommandException(
        'boom',
        errorCode: 'socket_not_found',
      );
      expect(isServerDownException(socket), isTrue);
    });

    test('条件2b: message 表示连接被拒绝时为 true', () {
      final e = HerdrCommandException(
        'herdr command failed: Error: connect ECONNREFUSED 127.0.0.1:41999',
      );
      expect(isServerDownException(e), isTrue);
    });

    test('条件2b: message 表示 socket 不存在时为 true', () {
      final e = HerdrCommandException(
        'herdr command failed: cannot open socket: no such file or directory',
      );
      expect(isServerDownException(e), isTrue);

      final socketMissing = HerdrCommandException(
        'herdr command failed: socket /tmp/herdr.sock not found',
      );
      expect(isServerDownException(socketMissing), isTrue);
    });

    test('条件2b: message 表示 server 已停止时为 true', () {
      final e = HerdrCommandException(
        'herdr command failed: server is not running',
      );
      expect(isServerDownException(e), isTrue);
    });

    test('条件3: SSH/transport 层确定性连接断开 (SshConnectionError) 时为 true', () {
      expect(
        isServerDownException(SshConnectionError('Connection lost')),
        isTrue,
      );
      expect(
        isServerDownException(SshConnectionError('Not connected')),
        isTrue,
      );
      expect(
        isServerDownException(SshConnectionError('ssh channel closed')),
        isTrue,
      );
      expect(
        isServerDownException(SshConnectionError('socket closed by peer')),
        isTrue,
      );
      // 命令执行中的连接断开（被包装的 cause 表示连接断开的情况）
      expect(
        isServerDownException(SshConnectionError('Connection reset by peer')),
        isTrue,
      );
    });

    test('条件3b: 瞬时错误 (SshConnectionError) 为 false（交给自动重连）', () {
      // 超时属于瞬时错误。若判成 server-down，会因轮询停止 + SnackBar
      // 而无法自然恢复（M1 误判）。
      expect(
        isServerDownException(
          SshConnectionError('Command execution timed out'),
        ),
        isFalse,
      );
      // 命令执行失败（例如远端命令不存在、非零退出）也属于瞬时错误。
      expect(
        isServerDownException(SshConnectionError('Failed to execute command')),
        isFalse,
      );
      expect(
        isServerDownException(
          SshConnectionError('Failed to execute command: herdr: boom'),
        ),
        isFalse,
      );
      // 连接参数的校验错误等也不算 server-down
      expect(
        isServerDownException(SshConnectionError('Invalid port number: 0')),
        isFalse,
      );
    });

    test('target-not-found 不算 server-down', () {
      final e = HerdrCommandException('boom', errorCode: 'pane_not_found');
      expect(isServerDownException(e), isFalse);

      final typed = HerdrTargetNotFoundException(
        kind: HerdrTargetNotFoundKind.pane,
        message: 'no pane',
        errorCode: 'pane_not_found',
      );
      expect(isServerDownException(typed), isFalse);
    });

    test('不匹配的异常为 false', () {
      expect(isServerDownException(Exception('other')), isFalse);
      expect(
        isServerDownException(
          HerdrProtocolMismatchException(supported: 17, actual: 16),
        ),
        isFalse,
      );
      expect(
        isServerDownException(
          HerdrCommandException('boom', errorCode: 'internal_error'),
        ),
        isFalse,
      );
      expect(
        isServerDownException(
          HerdrCommandException('boom', errorCode: 'pane_not_found'),
        ),
        isFalse,
      );
    });
  });

  group('isHerdrTargetNotFound', () {
    test('是 HerdrTargetNotFoundException 的直接实例时为 true', () {
      expect(
        isHerdrTargetNotFound(
          HerdrTargetNotFoundException(
            kind: HerdrTargetNotFoundKind.pane,
            message: 'no pane',
            errorCode: 'pane_not_found',
          ),
        ),
        isTrue,
      );
    });

    test('errorCode 为 pane/tab/workspace_not_found 时为 true', () {
      expect(
        isHerdrTargetNotFound(
          HerdrCommandException('boom', errorCode: 'pane_not_found'),
        ),
        isTrue,
      );
      expect(
        isHerdrTargetNotFound(
          HerdrCommandException('boom', errorCode: 'tab_not_found'),
        ),
        isTrue,
      );
      expect(
        isHerdrTargetNotFound(
          HerdrCommandException('boom', errorCode: 'workspace_not_found'),
        ),
        isTrue,
      );
    });

    test('server-down 类代码及其他情况为 false', () {
      expect(
        isHerdrTargetNotFound(
          HerdrCommandException('boom', errorCode: 'server_not_running'),
        ),
        isFalse,
      );
      expect(
        isHerdrTargetNotFound(
          HerdrCommandException('boom', errorCode: 'internal_error'),
        ),
        isFalse,
      );
      expect(
        isHerdrTargetNotFound(HerdrCommandException('boom', exitCode: 1)),
        isFalse,
      );
      expect(isHerdrTargetNotFound(HerdrServerNotRunningException()), isFalse);
      expect(isHerdrTargetNotFound(Exception('other')), isFalse);
    });
  });

  group('herdrTargetNotFoundKindForCode', () {
    test('把 pane/tab/workspace_not_found 转成 kind', () {
      expect(
        herdrTargetNotFoundKindForCode('pane_not_found'),
        HerdrTargetNotFoundKind.pane,
      );
      expect(
        herdrTargetNotFoundKindForCode('tab_not_found'),
        HerdrTargetNotFoundKind.tab,
      );
      expect(
        herdrTargetNotFoundKindForCode('workspace_not_found'),
        HerdrTargetNotFoundKind.workspace,
      );
    });

    test('未知代码与 null 返回 null', () {
      expect(herdrTargetNotFoundKindForCode('internal_error'), isNull);
      expect(herdrTargetNotFoundKindForCode(null), isNull);
    });
  });

  group('isHerdrInvalidKey（R9 防御性分类）', () {
    test('errorCode 为 invalid_key 时为 true', () {
      expect(kHerdrInvalidKeyErrorCodes, contains('invalid_key'));
      final e = HerdrCommandException(
        'herdr command failed: unsupported key Home',
        exitCode: 1,
        errorCode: 'invalid_key',
      );
      expect(isHerdrInvalidKey(e), isTrue);
    });

    test('target-not-found / server-down / 其他情况为 false', () {
      expect(
        isHerdrInvalidKey(
          HerdrCommandException('boom', errorCode: 'pane_not_found'),
        ),
        isFalse,
      );
      expect(
        isHerdrInvalidKey(
          HerdrCommandException('boom', errorCode: 'server_not_running'),
        ),
        isFalse,
      );
      expect(
        isHerdrInvalidKey(HerdrCommandException('boom', exitCode: 1)),
        isFalse,
      );
      expect(
        isHerdrInvalidKey(
          HerdrTargetNotFoundException(
            kind: HerdrTargetNotFoundKind.pane,
            message: 'no pane',
          ),
        ),
        isFalse,
      );
      expect(isHerdrInvalidKey(Exception('other')), isFalse);
    });
  });
}
