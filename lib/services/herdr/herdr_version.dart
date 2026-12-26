import 'herdr_protocols.g.dart';

export 'herdr_protocols.g.dart';

/// 主 preflight：client/server protocol 是否不低于最小编号（>= 17）。
// inventory: HERDR-VER-003
bool isHerdrProtocolSupported(int protocol) =>
    protocol >= kHerdrMinSupportedProtocol;

/// caret：是否在支持的 protocol allow-list 内。
// inventory: HERDR-VER-004
bool isHerdrCaretProtocolSupported(int protocol) =>
    kHerdrCaretSupportedProtocols.contains(protocol);

/// 普通显示的链接读取（`hyperlinks`）：是否在支持的 protocol allow-list
/// 内（herdr OSC 8 超链接实验功能）。
bool isHerdrHyperlinkProtocolSupported(int protocol) =>
    kHerdrHyperlinkSupportedProtocols.contains(protocol);

/// 滚动模式的链接读取（`scrollback-links`）：是否在支持的 protocol
/// allow-list 内（herdr OSC 8 超链接实验功能）。
bool isHerdrScrollbackLinkProtocolSupported(int protocol) =>
    kHerdrScrollbackLinkSupportedProtocols.contains(protocol);
