import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';

import '../../theme/design_colors.dart';
import '../../l10n/l10n_ext.dart';
import '../../services/speech/speech_input_service.dart';

/// speech_to_text 在"没有听到语音"时上报的平台错误码。
const Set<String> _noSpeechErrorCodes = {
  'error_no_match',
  'error_speech_timeout',
};

/// 入力ダイアログのコンテンツ（Enter=改行、Ctrl/Cmd+Enter=送信）
class InputDialogContent extends StatefulWidget {
  // inventory: LEGACY-0088
  final String initialValue;
  final void Function(String value) onValueChanged;
  final Future<void> Function(String value) onSend;

  /// 语音输入实现，不传则用平台实现。
  final SpeechInputService? speech;

  const InputDialogContent({
    super.key,
    this.initialValue = '',
    this.speech,
    required this.onValueChanged,
    required this.onSend,
  });

  @override
  State<InputDialogContent> createState() => InputDialogContentState();
}

class InputDialogContentState extends State<InputDialogContent> {
  late final TextEditingController _controller;
  late final FocusNode _focusNode;
  late final ScrollController _scrollController;
  late final SpeechInputService _speech;
  bool _isSending = false;
  bool _isListening = false;
  bool _isStartingVoice = false;
  String _voiceBase = '';
  String _lastVoiceText = '';

  /// 面板内部的语音提示（不可用 / 出错）。面板是 modal 路由，会盖住页面级
  /// SnackBar，所以提示必须显示在面板自己的子树里。
  String? _voiceMessage;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialValue);
    _focusNode = FocusNode();
    _scrollController = ScrollController();
    _speech = widget.speech ?? PlatformSpeechInputService();
    // キーイベントをハンドルするためにonKeyEventを設定
    _focusNode.onKeyEvent = _handleKeyEvent;
    // テキスト変更時に親へ通知
    _controller.addListener(_onTextChanged);
    // 自動フォーカス（カーソルを末尾に）
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusNode.requestFocus();
      // カーソルを末尾に移動
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    });
  }

  void _onTextChanged() {
    widget.onValueChanged(_controller.text);
  }

  /// 切换语音输入：未监听时开始监听，监听中则停止。
  Future<void> _toggleVoice() async {
    if (_isListening) {
      await _stopVoice();
      return;
    }
    // 初始化期间的重复点击直接忽略，避免重复启动识别。
    if (_isStartingVoice) return;
    _isStartingVoice = true;
    final bool available;
    try {
      available = await _speech.initialize();
    } finally {
      _isStartingVoice = false;
    }
    if (!mounted) return;
    if (!available) {
      final message = context.l10n.termVoiceUnavailable;
      setState(() => _voiceMessage = message);
      return;
    }
    _voiceBase = _controller.text;
    _lastVoiceText = '';
    setState(() {
      _isListening = true;
      // 新一轮语音开始，上一轮的提示不再相关。
      _voiceMessage = null;
    });
    await _speech.listen(onResult: _onVoiceResult, onError: _onVoiceError);
  }

  /// 停止监听（未监听时不做任何事）。
  Future<void> _stopVoice() async {
    if (!_isListening) return;
    setState(() => _isListening = false);
    await _speech.stop();
  }

  /// 识别结果追加到开始监听前的文本后面；最终结果到来后停止监听。
  void _onVoiceResult(String text, bool isFinal) {
    // 停止后平台补发的结果直接丢弃。
    if (!mounted || !_isListening) return;
    // 用户在识别期间手动改过输入框：识别让位，不覆盖手改内容。
    if (_controller.text != '$_voiceBase$_lastVoiceText') {
      _stopVoice();
      return;
    }
    _lastVoiceText = text;
    _controller.value = TextEditingValue(
      text: '$_voiceBase$text',
      selection: TextSelection.collapsed(
        offset: _voiceBase.length + text.length,
      ),
    );
    if (isFinal) {
      _stopVoice();
    }
  }

  /// 识别出错：停止监听，并在面板内按错误码提示。
  ///
  /// 没有听到语音时提示再点一次，其余错误按一般出错提示。
  void _onVoiceError(String errorCode) {
    if (!mounted) return;
    _stopVoice();
    final message = _noSpeechErrorCodes.contains(errorCode)
        ? context.l10n.termVoiceNoSpeech
        : context.l10n.termVoiceError;
    setState(() => _voiceMessage = message);
  }

  /// Returns true when an IME composition range is open.
  bool get _isImeActive {
    final composing = _controller.value.composing;
    return composing.isValid && !composing.isCollapsed;
  }

  @override
  void dispose() {
    if (_isListening) {
      _isListening = false;
      unawaited(_speech.stop());
    }
    _controller.removeListener(_onTextChanged);
    _focusNode.onKeyEvent = null;
    _focusNode.dispose();
    _controller.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// キーイベントをハンドル（Enter=改行、Ctrl/Cmd+Enter=送信）。
  ///
  /// HW キーボードでは Enter を改行として挿入し、Ctrl/Cmd+Enter でのみ送信する。
  /// IME 変換中（composing）は plain Enter を IME に譲り（ignored）、
  /// Ctrl/Cmd+Enter は消費のみ行う（送信・改行ともしない・制御文字混入防止）。
  /// 送信は KeyDown イベントのみで、リピート（長押し）による再送信は行わない。
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final isEnterKey =
        event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter;
    if ((event is KeyDownEvent || event is KeyRepeatEvent) && isEnterKey) {
      if (_isImeActive) {
        // IME 変換中: Ctrl/Cmd+Enter は消費のみ・plain Enter は IME に譲る
        if (HardwareKeyboard.instance.isControlPressed ||
            HardwareKeyboard.instance.isMetaPressed) {
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      }
      if (HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed) {
        // Ctrl/Cmd+Enter: 送信（KeyDown のみ・リピートは再送信しない）
        if (event is KeyDownEvent) {
          _handleSend();
        }
        return KeyEventResult.handled;
      }
      // Enter: 改行を挿入（KeyDown/KeyRepeat とも・長押しで連続改行）
      _insertNewline();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 現在のカーソル位置に改行を挿入
  void _insertNewline() {
    final text = _controller.text;
    final selection = _controller.selection;
    final newText = text.replaceRange(selection.start, selection.end, '\n');
    _controller.value = TextEditingValue(
      text: newText,
      selection: TextSelection.collapsed(offset: selection.start + 1),
    );
  }

  Future<void> _handleSend() async {
    if (_isSending) return;
    setState(() => _isSending = true);
    try {
      await widget.onSend(_controller.text);
    } finally {
      if (mounted) {
        setState(() => _isSending = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.of(context).viewInsets.bottom,
        left: 16,
        right: 16,
        top: 16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Text(
                context.l10n.termEnterCommand,
                style: GoogleFonts.spaceGrotesk(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: colorScheme.onSurface,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isDark
                      ? DesignColors.keyBackground
                      : DesignColors.keyBackgroundLight,
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  context.l10n.termCtrlCmdEnterSend,
                  style: GoogleFonts.jetBrainsMono(
                    fontSize: 10,
                    color: isDark
                        ? DesignColors.textMuted
                        : DesignColors.textMutedLight,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ConstrainedBox(
            constraints: const BoxConstraints(
              maxHeight: 200, // 最大高さを制限してスクロール可能に
            ),
            child: TextField(
              controller: _controller,
              focusNode: _focusNode,
              scrollController: _scrollController,
              maxLines: null, // 無制限にして内部スクロール
              minLines: 1,
              keyboardType: TextInputType.multiline,
              textInputAction: TextInputAction
                  .newline, // ソフトキーボードの Enter を改行アクションにする（送信アクションは発生させない）
              style: GoogleFonts.jetBrainsMono(color: colorScheme.onSurface),
              decoration: InputDecoration(
                hintText: context.l10n.termCommandHint,
                hintStyle: GoogleFonts.jetBrainsMono(
                  color: isDark
                      ? DesignColors.textMuted
                      : DesignColors.textMutedLight,
                ),
                filled: true,
                fillColor: isDark
                    ? DesignColors.inputDark
                    : DesignColors.inputLight,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: colorScheme.primary),
                ),
                contentPadding: const EdgeInsets.all(16),
                suffixIcon: IconButton(
                  icon: Icon(_isListening ? Icons.mic : Icons.mic_none),
                  tooltip: _isListening
                      ? context.l10n.termVoiceListening
                      : context.l10n.termVoiceInput,
                  color: _isListening ? colorScheme.primary : null,
                  onPressed: _toggleVoice,
                ),
              ),
            ),
          ),
          if (_voiceMessage != null) ...[
            const SizedBox(height: 8),
            Text(
              _voiceMessage!,
              style: GoogleFonts.spaceGrotesk(
                fontSize: 12,
                color: colorScheme.error,
              ),
            ),
          ],
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => Navigator.pop(context),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: colorScheme.onSurface,
                    side: BorderSide(
                      color: colorScheme.onSurface.withValues(alpha: 0.3),
                    ),
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: Text(
                    context.l10n.termCancel,
                    style: GoogleFonts.spaceGrotesk(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                flex: 2,
                child: ElevatedButton(
                  onPressed: _isSending ? null : _handleSend,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: colorScheme.primary,
                    foregroundColor: colorScheme.onPrimary,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                  child: _isSending
                      ? SizedBox(
                          width: 20,
                          height: 20,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: colorScheme.onPrimary,
                          ),
                        )
                      : Text(
                          context.l10n.termExecute,
                          style: GoogleFonts.spaceGrotesk(
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }
}

/// Factory that exposes [InputDialogContent] for widget tests.
///
/// Production code must never call this function.
@visibleForTesting
// inventory: TERM-SCREEN-004
Widget buildInputDialogContentForTesting({
  String initialValue = '',
  SpeechInputService? speech,
  required void Function(String value) onValueChanged,
  required Future<void> Function(String value) onSend,
}) {
  return InputDialogContent(
    initialValue: initialValue,
    speech: speech,
    onValueChanged: onValueChanged,
    onSend: onSend,
  );
}
