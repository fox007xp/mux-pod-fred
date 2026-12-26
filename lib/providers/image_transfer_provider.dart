import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';

import '../services/image/image_converter.dart';
import '../services/sftp/sftp_service.dart';
import '../widgets/image_transfer_confirm_dialog.dart';
import '../l10n/l10n_lookup.dart';
import 'settings_provider.dart';
import 'ssh_provider.dart';

/// 图片传输阶段
enum ImageTransferPhase {
  idle,
  picking,
  confirming,
  converting,
  uploading,
  injecting,
  completed,
  error,
}

/// 画像転送状態
class ImageTransferState {
  final ImageTransferPhase phase;
  final double uploadProgress;
  final String? lastUploadedPath;
  final String? errorMessage;
  final Uint8List? pickedImageBytes;
  final String? pickedImageName;
  final String? pendingRemotePath;

  const ImageTransferState({
    this.phase = ImageTransferPhase.idle,
    this.uploadProgress = 0.0,
    this.lastUploadedPath,
    this.errorMessage,
    this.pickedImageBytes,
    this.pickedImageName,
    this.pendingRemotePath,
  });

  bool get canPick =>
      phase == ImageTransferPhase.idle || phase == ImageTransferPhase.completed;

  ImageTransferState copyWith({
    ImageTransferPhase? phase,
    double? uploadProgress,
    String? lastUploadedPath,
    String? errorMessage,
    Uint8List? pickedImageBytes,
    String? pickedImageName,
    String? pendingRemotePath,
  }) {
    return ImageTransferState(
      phase: phase ?? this.phase,
      uploadProgress: uploadProgress ?? this.uploadProgress,
      lastUploadedPath: lastUploadedPath ?? this.lastUploadedPath,
      errorMessage: errorMessage ?? this.errorMessage,
      pickedImageBytes: pickedImageBytes ?? this.pickedImageBytes,
      pickedImageName: pickedImageName ?? this.pickedImageName,
      pendingRemotePath: pendingRemotePath ?? this.pendingRemotePath,
    );
  }
}

/// 管理图片传输的 Notifier
class ImageTransferNotifier extends Notifier<ImageTransferState> {
  final _imagePicker = ImagePicker();
  final _sftpService = SftpService();
  StreamSubscription? _connectionSub;

  @override
  ImageTransferState build() {
    ref.onDispose(() {
      _connectionSub?.cancel();
    });
    return const ImageTransferState();
  }

  /// 选择图片
  Future<void> pickImage(ImageSource source) async {
    if (!state.canPick) return;

    state = const ImageTransferState(phase: ImageTransferPhase.picking);

    try {
      final xFile = await _imagePicker.pickImage(source: source);
      if (xFile == null) {
        state = const ImageTransferState(phase: ImageTransferPhase.idle);
        return;
      }

      final bytes = await xFile.readAsBytes();
      final settings = ref.read(settingsProvider);
      final filename = SftpService.generateFilename(
        'img_',
        _extensionFromPath(xFile.path),
      );
      final remotePath = '${settings.imageRemotePath}$filename';

      state = ImageTransferState(
        phase: ImageTransferPhase.confirming,
        pickedImageBytes: bytes,
        pickedImageName: xFile.name,
        pendingRemotePath: remotePath,
      );
    } catch (e) {
      state = ImageTransferState(
        phase: ImageTransferPhase.error,
        errorMessage: lookupL10n().imgTransferPickFailed('$e'),
      );
    }
  }

  /// 确认路径后执行上传
  ///
  /// [options] 传入对话框确认的全部设置（含覆盖项）。
  Future<String?> confirmAndUpload({
    required ImageTransferOptions options,
  }) async {
    if (state.phase != ImageTransferPhase.confirming ||
        state.pickedImageBytes == null) {
      return null;
    }

    final sshClient = ref.read(sshProvider.notifier).client;
    if (sshClient == null || !sshClient.isConnected) {
      state = ImageTransferState(
        phase: ImageTransferPhase.error,
        errorMessage: lookupL10n().imgTransferSshNotAvailable,
      );
      return null;
    }

    // SSH切断監視
    _connectionSub?.cancel();
    _connectionSub = sshClient.connectionStateStream.listen((connState) {
      if (state.phase == ImageTransferPhase.uploading ||
          state.phase == ImageTransferPhase.converting) {
        state = ImageTransferState(
          phase: ImageTransferPhase.error,
          errorMessage: lookupL10n().imgTransferSshLostDuringUpload,
        );
      }
    });

    var remotePath = options.remotePath;

    try {
      var bytes = state.pickedImageBytes!;

      // 格式转换与尺寸调整（取自 options）
      final format = ImageOutputFormat.fromString(options.outputFormat);
      final needsConvert =
          format != ImageOutputFormat.original || options.needsResize;
      if (needsConvert) {
        state = state.copyWith(phase: ImageTransferPhase.converting);
        final result = await ImageConverter.convert(
          bytes: bytes,
          format: format,
          jpegQuality: options.jpegQuality,
          autoResize: options.needsResize,
          maxWidth: options.effectiveMaxWidth,
          maxHeight: options.effectiveMaxHeight,
          l10n: lookupL10n(),
        );
        bytes = result.bytes;
        // 扩展名变化时更新路径
        final dir = remotePath.substring(0, remotePath.lastIndexOf('/') + 1);
        final baseName = remotePath.substring(remotePath.lastIndexOf('/') + 1);
        final nameWithoutExt = baseName.contains('.')
            ? baseName.substring(0, baseName.lastIndexOf('.'))
            : baseName;
        remotePath = '$dir$nameWithoutExt.${result.extension}';
      }

      // 上传
      state = state.copyWith(
        phase: ImageTransferPhase.uploading,
        uploadProgress: 0.0,
      );

      final sftp = await sshClient.openSftp();
      // 注意：不调用 sftp.close()。SshClient.openSftp() 返回缓存共享的
      // SftpClient，调用方不得调用 close()（ssh_client.dart 契约）。
      final dir = remotePath.substring(0, remotePath.lastIndexOf('/'));
      final filename = remotePath.substring(remotePath.lastIndexOf('/') + 1);

      final result = await _sftpService.upload(
        sftp: sftp,
        remoteDir: dir,
        filename: filename,
        bytes: bytes,
        onProgress: (progress) {
          state = state.copyWith(uploadProgress: progress);
        },
      );

      state = ImageTransferState(
        phase: ImageTransferPhase.completed,
        lastUploadedPath: result.remotePath,
        uploadProgress: 1.0,
      );

      return result.remotePath;
    } catch (e) {
      state = ImageTransferState(
        phase: ImageTransferPhase.error,
        errorMessage: lookupL10n().imgTransferUploadFailed('$e'),
      );
      return null;
    } finally {
      _connectionSub?.cancel();
      _connectionSub = null;
    }
  }

  /// 取消
  void cancel() {
    _connectionSub?.cancel();
    _connectionSub = null;
    state = const ImageTransferState(phase: ImageTransferPhase.idle);
  }

  /// 恢复为空闲状态
  void reset() {
    state = const ImageTransferState(phase: ImageTransferPhase.idle);
  }

  String _extensionFromPath(String path) {
    final dot = path.lastIndexOf('.');
    if (dot == -1) return 'png';
    return path.substring(dot + 1).toLowerCase();
  }
}

/// 图片传输 provider
final imageTransferProvider =
    NotifierProvider<ImageTransferNotifier, ImageTransferState>(() {
      return ImageTransferNotifier();
    });
