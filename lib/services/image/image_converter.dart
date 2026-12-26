import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:image/image.dart' as img;

import '../../l10n/app_localizations.dart';

/// 图片输出格式
enum ImageOutputFormat {
  original,
  png,
  jpeg;

  static ImageOutputFormat fromString(String value) {
    switch (value) {
      case 'png':
        return ImageOutputFormat.png;
      case 'jpeg':
        return ImageOutputFormat.jpeg;
      default:
        return ImageOutputFormat.original;
    }
  }
}

/// 图片转换结果
class ImageConvertResult {
  final Uint8List bytes;
  final String extension;

  const ImageConvertResult({required this.bytes, required this.extension});
}

/// 图片格式转换与缩放服务
///
/// 使用 `image` 包在 Isolate 中后台执行。
/// HEIC/HEIF 先通过 `flutter_image_compress` 调用原生 API 转成 JPEG。
class ImageConverter {
  /// 执行图片格式转换与尺寸缩放
  ///
  /// [bytes] 原始图片字节数据
  /// [format] 输出格式（original/png/jpeg）
  /// [jpegQuality] JPEG品質（1-100）
  /// [autoResize] 是否执行尺寸缩放
  /// [maxWidth] 最大宽度（0 = 无限制）
  /// [maxHeight] 最大高度（0 = 不限制）
  /// [l10n] 可选。为 null 时回退英文（兼容测试）。
  static Future<ImageConvertResult> convert({
    required Uint8List bytes,
    required ImageOutputFormat format,
    int jpegQuality = 85,
    bool autoResize = false,
    int maxWidth = 1920,
    int maxHeight = 1080,
    AppLocalizations? l10n,
  }) async {
    final detectedExt = detectExtension(bytes);

    // HEIC/HEIF 通过原生 API 预先转换为 JPEG
    Uint8List processedBytes = bytes;
    String effectiveExt = detectedExt;
    if (detectedExt == 'heic') {
      final converted = await _preProcessHeic(bytes, l10n);
      processedBytes = converted.bytes;
      effectiveExt = converted.extension;
    }

    // 无需转换时原样返回
    if (format == ImageOutputFormat.original && !autoResize) {
      return ImageConvertResult(bytes: processedBytes, extension: effectiveExt);
    }

    // 在 Isolate 中后台执行（避免阻塞 UI 线程）
    return await Isolate.run(
      () => _processImage(
        bytes: processedBytes,
        format: format,
        jpegQuality: jpegQuality,
        autoResize: autoResize,
        maxWidth: maxWidth,
        maxHeight: maxHeight,
        sourceExtension: effectiveExt,
        l10n: l10n,
      ),
    );
  }

  /// 将 HEIC/HEIF 通过原生 API 转换为 JPEG
  static Future<ImageConvertResult> _preProcessHeic(
    Uint8List bytes,
    AppLocalizations? l10n,
  ) async {
    try {
      final result = await FlutterImageCompress.compressWithList(
        bytes,
        quality: 95,
        format: CompressFormat.jpeg,
      );
      if (result.isEmpty) {
        throw FormatException(
          l10n?.imgTransferHeicEmptyResult ??
              'Native HEIC conversion returned empty result',
        );
      }
      return ImageConvertResult(
        bytes: Uint8List.fromList(result),
        extension: 'jpg',
      );
    } catch (e) {
      if (e is FormatException) rethrow;
      throw FormatException(
        l10n?.imgTransferHeicConvertFailed('$e') ??
            'Failed to convert HEIC image: $e',
      );
    }
  }

  /// 在 Isolate 内部执行的图片处理
  static ImageConvertResult _processImage({
    required Uint8List bytes,
    required ImageOutputFormat format,
    required int jpegQuality,
    required bool autoResize,
    required int maxWidth,
    required int maxHeight,
    required String sourceExtension,
    AppLocalizations? l10n,
  }) {
    final image = img.decodeImage(bytes);
    if (image == null) {
      throw FormatException(
        l10n?.imgTransferDecodeFailed ?? 'Failed to decode image',
      );
    }

    var processed = image;

    // 尺寸缩放
    if (autoResize) {
      final needsResize =
          (maxWidth > 0 && processed.width > maxWidth) ||
          (maxHeight > 0 && processed.height > maxHeight);
      if (needsResize) {
        // 保持宽高比进行缩放
        final widthRatio = maxWidth > 0 ? processed.width / maxWidth : 0.0;
        final heightRatio = maxHeight > 0 ? processed.height / maxHeight : 0.0;
        final ratio = widthRatio > heightRatio ? widthRatio : heightRatio;
        if (ratio > 1.0) {
          processed = img.copyResize(
            processed,
            width: (processed.width / ratio).round(),
            height: (processed.height / ratio).round(),
          );
        }
      }
    }

    // 格式转换
    switch (format) {
      case ImageOutputFormat.png:
        return ImageConvertResult(
          bytes: Uint8List.fromList(img.encodePng(processed)),
          extension: 'png',
        );
      case ImageOutputFormat.jpeg:
        return ImageConvertResult(
          bytes: Uint8List.fromList(
            img.encodeJpg(processed, quality: jpegQuality),
          ),
          extension: 'jpg',
        );
      case ImageOutputFormat.original:
        // 仅缩放尺寸（按原格式重新编码）
        final ext = sourceExtension;
        if (ext == 'jpg' || ext == 'jpeg') {
          return ImageConvertResult(
            bytes: Uint8List.fromList(
              img.encodeJpg(processed, quality: jpegQuality),
            ),
            extension: ext,
          );
        }
        return ImageConvertResult(
          bytes: Uint8List.fromList(img.encodePng(processed)),
          extension: 'png',
        );
    }
  }

  /// 根据字节数据的文件头魔数（magic bytes）识别文件格式
  static String detectExtension(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'jpg';
    }
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return 'png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return 'gif';
    }
    // HEIF/HEIC: ISOBMFF ftyp box
    if (bytes.length >= 12 &&
        bytes[4] == 0x66 &&
        bytes[5] == 0x74 &&
        bytes[6] == 0x79 &&
        bytes[7] == 0x70) {
      final brand = String.fromCharCodes(bytes.sublist(8, 12));
      if (const {
        'heic',
        'heix',
        'hevc',
        'hevx',
        'heim',
        'heis',
        'hevm',
        'hevs',
        'mif1',
      }.contains(brand)) {
        return 'heic';
      }
    }
    return 'png'; // 默认格式
  }
}
