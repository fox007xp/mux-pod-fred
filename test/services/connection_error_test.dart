import 'dart:async';

import 'package:flutter_muxpod/services/connection_error.dart';
import 'package:flutter_muxpod/services/ssh/ssh_authentication_error.dart';
import 'package:flutter_muxpod/services/ssh/ssh_proxy_connection_error.dart';
import 'package:flutter_muxpod/services/tmux/tmux_contract.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('readableErrorText', () {
    test('known error types give their message without the class name', () {
      // 已知类型返回 message，不走 toString()。
      expect(
        readableErrorText(SshConnectionError('连接失败：boom', Exception('cause'))),
        '连接失败：boom',
      );
      expect(
        readableErrorText(SshAuthenticationError('认证失败：denied')),
        '认证失败：denied',
      );
      expect(
        readableErrorText(
          SshProxyConnectionError('jump host unreachable', null, 0, 'jump', 22),
        ),
        'jump host unreachable',
      );
      // SshConnectionError 的子类（没有定义 toString）也能通过 message 读到。
      expect(
        readableErrorText(TmuxCommandException('list-sessions failed')),
        'list-sessions failed',
      );
    });

    test('class name prefixes of other errors are removed', () {
      expect(
        readableErrorText(Exception('Connection not found')),
        'Connection not found',
      );
      expect(
        readableErrorText(StateError('SSH connection is not available')),
        'SSH connection is not available',
      );
      expect(
        readableErrorText(
          TimeoutException('Future not completed', const Duration(seconds: 10)),
        ),
        'Future not completed',
      );
    });

    test('text without a class name prefix is returned as is', () {
      expect(readableErrorText('plain string'), 'plain string');
      expect(
        readableErrorText(RangeError.range(5, 0, 2)),
        'Invalid value: Not in inclusive range 0..2: 5',
      );
      expect(
        readableErrorText(Exception('Custom Error: table missing')),
        'Custom Error: table missing',
      );
      // 带信息的 Dart 默认文案原样保留。
      expect(
        readableErrorText(ArgumentError.value(-1, 'port', 'must be positive')),
        'Invalid argument (port): must be positive: -1',
      );
    });

    test('returns null when there is no readable text', () {
      expect(readableErrorText(Exception()), isNull);
      expect(readableErrorText(Exception('')), isNull);
      expect(readableErrorText(SshConnectionError('')), isNull);
      expect(readableErrorText(StateError('')), isNull);
    });
  });
}
