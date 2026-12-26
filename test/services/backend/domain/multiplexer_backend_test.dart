import 'package:flutter_muxpod/services/backend/domain/multiplexer_backend.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('MultiplexerBackendKind', () {
    test('exposes unknown, tmux and herdr', () {
      expect(MultiplexerBackendKind.values, hasLength(3));
      expect(
        MultiplexerBackendKind.values,
        containsAll([
          MultiplexerBackendKind.unknown,
          MultiplexerBackendKind.tmux,
          MultiplexerBackendKind.herdr,
        ]),
      );
    });

    test('unknown is the connection-pending initial value', () {
      // 仅作为连接前页面本地初始值使用（A7 / L0-b-14）。
      // 不做持久化：虽然 JSON 序列化走 ActiveSession.toJson 的 backend.name，
      // 但不存在把 unknown 持久化到磁盘的代码路径。
      expect(
        MultiplexerBackendKind.values.first,
        MultiplexerBackendKind.unknown,
      );
    });
  });
}
