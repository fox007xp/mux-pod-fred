import 'package:flutter_file_dialog/flutter_file_dialog.dart';

/// 通过「另存为」对话框导出文件的抽象。
///
/// 将已经下载到设备本地的临时文件复制到用户选定的保存位置（Android 的
/// ACTION_CREATE_DOCUMENT / iOS 导出模式）复制并保存。
abstract class SaveAsExporter {
  /// 将 [sourceFilePath] 复制到用户选择的位置，并返回**表示保存位置的展示用路径片段**。
  ///
  /// - 取消时返回 `null`。
  /// - 返回值**只是 content URI path 部分的片段而非真实路径**（Android 的
  ///   `saveFile` 返回 `destinationFileUri.path`。例如 DownloadsProvider 中
  ///   `/document/msf%3A...`、ExternalStorage 上
  ///   `/document/primary%3ADownload%2Fsample.txt` 这样的标识符）。文件名本身
  ///   也不是该路径，仅用于保存目标的显示（如 SnackBar）。
  /// - 失败（异常）原样向上传播（由调用方报告错误）。
  Future<String?> export(String sourceFilePath);
}

/// 基于 [flutter_file_dialog] 的 [SaveAsExporter] 实现。
class FfdSaveAsExporter implements SaveAsExporter {
  const FfdSaveAsExporter();

  @override
  Future<String?> export(String sourceFilePath) async {
    return FlutterFileDialog.saveFile(
      params: SaveFileDialogParams(sourceFilePath: sourceFilePath),
    );
  }
}
