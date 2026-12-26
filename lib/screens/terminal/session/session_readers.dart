// reader/writer 的后端构造（session-readers，迁自原 L1521-1589 / L1754-1778）。
//
// - tmux：构造 TmuxPaneContentReader。
// - 测试注入：优先使用 widget.paneContentReader（仅 content，无 geometry）。
// - herdr：HerdrPaneContentReader / 缓存 / frame reader 委托给 herdr 领域
// （`SessionHerdrPort`）（避免重复持有，见仲裁方案 §6）。

import '../../../../providers/ssh_provider.dart';
import '../../../../services/backend/domain/herdr_pane_writer.dart';
import '../../../../services/backend/domain/multiplexer_backend.dart'
    show MultiplexerBackendKind;
import '../../../../services/backend/domain/pane_content_reader.dart';
import '../../../../services/tmux/tmux_pane_content_reader.dart';
import '../../../../services/backend/domain/tmux_pane_writer.dart';
import '../../../../services/herdr/herdr_adapter.dart';
import '../../../../services/tmux/ssh_tmux_command_executor.dart';
import 'session_env.dart';
import 'session_runtime.dart';

/// 构造 reader/writer（注入给 `SessionRuntimeController.recreatePaneReader`）。
class SessionReaderComposer {
  SessionReaderComposer(this.env, this.runtime);

  final SessionEnv env;
  final SessionRuntimeController runtime;

  /// 迁自 `_recreatePaneReader`（herdr 专属部分经 Env 获取）。
  void recreatePaneReader() {
    recreatePaneWriter();
    final isHerdr = runtime.backendKind == MultiplexerBackendKind.herdr;
    final injected = env.host.injectedPaneContentReader;
    final sshClient = env.ref.read(sshProvider.notifier).client;
    if (sshClient == null) return;

    if (injected != null) {
      runtime.paneReader = injected as PaneContentReader;
      runtime.frameReader = null; // 测试注入的 reader 仅提供 content（无 geometry）。
      // herdr：快照读取与 content reader 独立，统一走缓存
      // （唯一读取收口点，A5 / A3改）。即使使用测试注入 reader 也
      // 创建缓存以启用世代比对与重解析（与原 HEAD 一致）。
      if (isHerdr) {
        env.herdr.rebuildInjectedReaderCache(sshClient);
      }
    } else if (isHerdr) {
      // herdr：合成 content + geometry 的缓存 / caret 由 herdr 领域对象
      // （SessionHerdrPort.rebuildReaders）负责构建。
      env.herdr.rebuildReaders();
    } else {
      runtime.paneReader = TmuxPaneContentReader(sshClient.tmuxExecutor);
      runtime.frameReader = null;
    }
  }

  /// 迁自 `_recreatePaneWriter`（T8，后端切换点）。
  void recreatePaneWriter() {
    final sshClient = env.ref.read(sshProvider.notifier).client;
    if (sshClient == null) {
      runtime.paneWriter = null;
      return;
    }
    runtime.paneWriter = switch (runtime.backendKind) {
      MultiplexerBackendKind.herdr => HerdrPaneWriter(HerdrAdapter(sshClient)),
      MultiplexerBackendKind.tmux => TmuxPaneWriter(
        env.tmux,
        sshClient.tmuxExecutor,
      ),
      MultiplexerBackendKind.unknown => null,
    };
  }
}
