/// 外部链接启动的唯一入口（https/http 判定 + 系统外部浏览器启动）。
///
/// scheme 守卫遵循 [Uri.tryParse] 的 scheme 小写归一化规则：
/// `HTTPS:` / `Http:` 等大小写混写归一化后按 https/http 接受，
/// `javascript:` 等危险 scheme 不归一化并可靠拒绝（C1）。
/// 不采用 fail-closed（拒绝大写）方案，因为它违反 markdown 侧的一字不变契约。
library;

import 'package:url_launcher/url_launcher.dart';

/// 仅接受 https/http 的 scheme 守卫。
///
/// 除 `https://` / `http://`（scheme 大写经归一化后接受）以外均不抛异常，返回 `null`
/// （`#anchor`、`mailto:`、`data:`、`javascript:`、`file:` 等点击时忽略）。无副作用纯函数。
Uri? tryParseExternalHttpUri(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null) return null;
  final scheme = uri.scheme.toLowerCase();
  if (scheme != 'https' && scheme != 'http') return null;
  return uri;
}

/// 用系统外部浏览器打开 [uri]（参照 about_section / markdown 的既有写法）。
///
/// 若 `canLaunchUrl` 为 false（无浏览器、不支持该 scheme 等），静默忽略不执行任何操作
/// （不崩溃，诊断日志后续在跟进 Issue 中补充）。
Future<void> launchExternalUri(Uri uri) async {
  if (await canLaunchUrl(uri)) {
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
