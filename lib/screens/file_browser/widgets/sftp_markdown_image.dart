import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;

import '../../../providers/ssh_provider.dart';
import '../../../services/sftp/sftp_browser_service.dart';
import '../../../theme/design_colors.dart';

/// 相对路径图片 SFTP 解析结果的类型。
enum MarkdownImageResolvedKind {
  /// 通过与原 .md 相同服务器、相同认证的 SFTP 获取（计划 §L2-4 · 约定#7）。
  sftp,

  /// https/http 绝对 URL（仅在通过 localhost / 私网 IP 拦截后）。
  network,

  /// 拒绝（显示占位图），包括 data URI、其它 scheme、路径穿越等。
  denied,
}

/// 图片请求解析结果（[SftpMarkdownImage.resolveImage] 的返回值）。
class MarkdownImageResolution {
  const MarkdownImageResolution.sftp(String this.sftpPath)
    : kind = MarkdownImageResolvedKind.sftp,
      networkUri = null;

  const MarkdownImageResolution.network(Uri this.networkUri)
    : kind = MarkdownImageResolvedKind.network,
      sftpPath = null;

  const MarkdownImageResolution.denied()
    : kind = MarkdownImageResolvedKind.denied,
      sftpPath = null,
      networkUri = null;

  final MarkdownImageResolvedKind kind;

  /// 通过 SFTP 获取的绝对路径（仅 [kind] == sftp 时非 null）。
  final String? sftpPath;

  /// 通过网络获取的 Uri（仅 [kind] == network 时非 null）。
  final Uri? networkUri;
}

/// 用于安全显示 Markdown 远程图片的构建器组件（#10 · #11）。
///
/// 由 [imageBuilder] 调用的 [resolveImage] 负责所有安全判断（scheme、
/// IP、路径穿越），并按结果处理：
/// - 相对路径 → SFTP 解析（用 [SftpMarkdownImage] 获取，上限 5MB）
/// - https/http（非 localhost / 私网 IP）→ 网络获取
/// - data URI、其它 scheme、拒绝项 → 占位图 + alt（约定#7，data URI 解码不在本期范围）
///
/// ## 相对图片的 SFTP 解析（计划 §L3 图 2 · 约定#7）
/// 把 `.md` 的远程目录（[MarkdownPreviewScreen] 传入的
/// `entry.fullPath` 父目录）与其拼接 → 规范化 → 目录包含性检查
/// （规范化结果不在 .md 基础目录下则拒绝，拒绝用 `../`
/// 越界逃逸）→ 用 SftpBrowserService.readFileAsBytes 读取 → Image.memory。
/// 解析走与 .md 同服务器、同认证的 SFTP，不发外部 HTTP GET（无 SSRF 风险）。
///
/// ## 安全约束（计划 §L2-4 · R3/R4/L-2）
/// 为防止 https/http 自动向任意主机发起 GET（追踪、内网探测），
/// 拦截 localhost 与私网 IP。失败、超限或被拒绝时显示
/// 占位图，应用继续使用。
class SftpMarkdownImage extends ConsumerStatefulWidget {
  const SftpMarkdownImage({super.key, required this.path, required this.alt});

  /// SFTP 获取的绝对路径（[SftpMarkdownImage.resolveImage] 的通过结果）。
  final String path;

  /// 图片 alt 文本（加载失败时显示在占位图上）。
  final String? alt;

  /// 相对图片大小上限（5MB，计划 L2-4 的 kMaxImageBytes）。
  static const int kMaxImageBytes = 5 * 1024 * 1024;

  /// 安全解析 MarkdownBody 图片请求（Uri）的纯函数。
  ///
  /// 把判断逻辑从 Widget 中分离，便于结构验证（在 test 中直接检查 Uri），
  /// 同步执行且无副作用。
  ///
  /// - [uri]：传给 MarkdownBody imageBuilder 的图片 Uri（img 的 src）
  /// - [mdBaseDirectory]：.md 文件所在远程目录（`dirname(entry.fullPath)`）
  static MarkdownImageResolution resolveImage({
    required Uri uri,
    required String? mdBaseDirectory,
  }) {
    final scheme = uri.scheme.toLowerCase();

    // 无 scheme = 相对路径（或根相对路径）→ SFTP 解析（约定#7）
    if (scheme.isEmpty) {
      // .md 远程目录未知则无法解析 → 拒绝
      final base = mdBaseDirectory;
      if (base == null || base.isEmpty) {
        return const MarkdownImageResolution.denied();
      }
      final String resolved;
      if (uri.path.startsWith('/')) {
        // 根相对路径（以 / 开头）不在 .md 目录之下，
        // 会在目录包含性检查中被拒绝（D-3，明确规则）。
        resolved = SftpBrowserService.validatePath(uri.path);
      } else {
        // pathSegments 已完成 percent-decode 且仍保留 `..`
        // （已实测确认 dart:core Uri 实现如此）。
        resolved = SftpBrowserService.validatePath(
          p.posix.joinAll([base, ...uri.pathSegments]),
        );
      }
      if (!_isWithinBase(resolved, base)) {
        // 防路径穿越：拒绝 `../` 越界逃逸（计划 §L3 图 2 · LOW-1）
        return const MarkdownImageResolution.denied();
      }
      return MarkdownImageResolution.sftp(resolved);
    }

    // https/http 绝对 URL（scheme 校验 + localhost / 私网 IP 拦截）
    if (scheme == 'https' || scheme == 'http') {
      final host = uri.host;
      if (host.isEmpty || isBlockedHost(host)) {
        return const MarkdownImageResolution.denied();
      }
      return MarkdownImageResolution.network(uri);
    }

    // data URI、mailto、ftp、javascript、file 等 → 拒绝（占位图 + alt，
    // 按约定#7 data URI 解码不在本期范围，已写入 Open Questions）
    return const MarkdownImageResolution.denied();
  }

  /// 检测是否为 localhost / 回环 / 链路本地 / 私网 IP。
  ///
  /// 普通域名（无法解析为 IP 的字符串）放行（DNS 重绑定不在防护范围）。
  /// 当前 SDK 的 InternetAddress 没有 `isPrivate` / `isAny` 属性
  /// （已实测确认），因此显式判断 RFC 1918 网段。
  static bool isBlockedHost(String host) {
    final lower = host.toLowerCase();
    if (lower == 'localhost') return true;

    final addr = InternetAddress.tryParse(lower);
    if (addr == null) return false; // 普通域名 → 放行
    if (addr.isLoopback || addr.isLinkLocal) return true;

    if (addr.type == InternetAddressType.IPv4) {
      return _isBlockedIpv4(addr.rawAddress, 0);
    }

    final raw = addr.rawAddress;
    // IPv4-mapped IPv6（::ffff:0:0/96，如 ::ffff:127.0.0.1）会被按 IPv6 解析，
    // 导致 isLoopback/isLinkLocal 为 false 而被放行（实测如此）。
    // 检测其前缀（前 10 字节为 0、第 11~12 字节为 0xff），再取末尾
    // 4 字节按 IPv4 重新判定并拦截（R3 · 修复 MEDIUM-1）。
    final isV4Mapped =
        raw.length == 16 &&
        raw[0] == 0 &&
        raw[1] == 0 &&
        raw[2] == 0 &&
        raw[3] == 0 &&
        raw[4] == 0 &&
        raw[5] == 0 &&
        raw[6] == 0 &&
        raw[7] == 0 &&
        raw[8] == 0 &&
        raw[9] == 0 &&
        raw[10] == 0xFF &&
        raw[11] == 0xFF;
    if (isV4Mapped) {
      return _isBlockedIpv4(raw, 12);
    }
    // ::（unspecified）
    if (raw.every((b) => b == 0)) return true;
    // fc00::/7（unique local）
    if ((raw[0] & 0xFE) == 0xFC) return true;
    return false;
  }

  /// 判断 [offset] 起往后 4 字节作为 IPv4 是否允许放行。
  ///
  /// 拦截私网（10/8、172.16/12、192.168/16）、回环（127/8）、
  /// 链路本地（169.254/16）与未指定地址（0.0.0.0）。
  /// 普通 IPv4 与 IPv4-mapped IPv6（::ffff:x.x.x.x）共用此判断
  /// （mapped 类型上 isLoopback/isLinkLocal 失效，必须重判 · MEDIUM-1）。
  static bool _isBlockedIpv4(Uint8List raw, int offset) {
    // 127.0.0.0/8（回环地址）
    if (raw[offset] == 127) return true;
    // 169.254.0.0/16（链路本地）
    if (raw[offset] == 169 && raw[offset + 1] == 254) return true;
    // 10.0.0.0/8
    if (raw[offset] == 10) return true;
    // 172.16.0.0/12
    if (raw[offset] == 172 && raw[offset + 1] >= 16 && raw[offset + 1] <= 31) {
      return true;
    }
    // 192.168.0.0/16
    if (raw[offset] == 192 && raw[offset + 1] == 168) return true;
    // 0.0.0.0（未指定地址）也一并拦截
    if (raw[offset] == 0 &&
        raw[offset + 1] == 0 &&
        raw[offset + 2] == 0 &&
        raw[offset + 3] == 0) {
      return true;
    }
    return false;
  }

  /// 判断规范化后的路径是否位于基础目录之内（含目录本身）。
  ///
  /// 当基础目录是服务器根目录（`/`）时（.md 在根目录下，如 `/README.md`），
  /// 允许根目录下所有路径（以 `/` 开头的绝对路径）。
  /// `p.posix.normalize('/')` 结果仍是 `/`，直接用 `startsWith('//')` 判断会恒为 false
  /// 而导致所有相对图片被误拒（MEDIUM-2，过度拦截），此处专门避免。
  static bool _isWithinBase(String path, String baseDirectory) {
    final base = p.posix.normalize(baseDirectory);
    final normalized = p.posix.normalize(path);
    if (base == '/') {
      // 经 validatePath 处理后 normalized 始终是以 '/' 开头的绝对路径
      return normalized.startsWith('/');
    }
    return normalized == base || normalized.startsWith('$base/');
  }

  /// 拒绝或失败时的占位图（图标 + alt）。
  ///
  /// alt 为空时只显示图标。[icon] 可由调用方按原因替换
  /// 以区分原因（拦截时用 broken_image，网络
  /// 获取失败时用 image_not_supported 等）。
  static Widget placeholder({
    required String? alt,
    required String? title,
    required bool isDark,
    double? width,
    double? height,
    IconData icon = Icons.broken_image,
  }) {
    final label = (alt != null && alt.isNotEmpty) ? alt : title;
    final mutedColor = isDark
        ? DesignColors.textMuted
        : DesignColors.textMutedLight;
    return SizedBox(
      width: width,
      height: height,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 32, color: DesignColors.textMuted),
            if (label != null && label.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  label,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: mutedColor),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  ConsumerState<SftpMarkdownImage> createState() => _SftpMarkdownImageState();
}

class _SftpMarkdownImageState extends ConsumerState<SftpMarkdownImage> {
  Uint8List? _bytes;
  bool _failed = false;
  bool _disposed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    // 避免异步完成后对已销毁 Widget 调用 setState
    _disposed = true;
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final client = ref.read(sshProvider.notifier).client;
      if (client == null) {
        throw StateError('SSH client is not available');
      }
      // SftpClient 复用 openSftp() 缓存，不在这里 close
      // （遵循 939a298 防通道耗尽约定 · close 规则 R0）。
      final sftp = await client.openSftp();
      // 包含上限+1 字节读取以检测截断（SftpBrowserService 契约）
      final result = await SftpBrowserService.readFileAsBytes(
        sftp,
        widget.path,
        maxBytes: SftpMarkdownImage.kMaxImageBytes,
      );
      if (_disposed) return;
      setState(() => _bytes = result.bytes);
    } catch (_) {
      // 失败或超过 5MB（PreviewTooLargeException）时显示占位图继续
      if (_disposed) return;
      setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (_failed) {
      return SftpMarkdownImage.placeholder(
        alt: widget.alt,
        title: null,
        isDark: isDark,
      );
    }
    final bytes = _bytes;
    if (bytes == null) {
      // 加载中（简洁的加载指示器）
      return const SizedBox(
        width: 120,
        height: 60,
        child: Center(
          child: SizedBox(
            width: 16,
            height: 16,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
        ),
      );
    }
    return Image.memory(
      bytes,
      errorBuilder: (context, error, stackTrace) =>
          SftpMarkdownImage.placeholder(
            alt: widget.alt,
            title: null,
            isDark: isDark,
          ),
    );
  }
}
