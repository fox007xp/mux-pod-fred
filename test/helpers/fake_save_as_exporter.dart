import 'package:flutter_muxpod/services/download/save_as_exporter.dart';

/// [SaveAsExporter] 的测试 fake（providers / widgets 共用）。
///
/// - 原样返回 [result]（null 表示 Save-As 取消）；若设置了 [error]，
///   则 `export()` 会 throw。
/// - 把调用方传入的文件路径记录到 [calls]（用于验证是否以 tmp 路径调用）。
class FakeSaveAsExporter implements SaveAsExporter {
  FakeSaveAsExporter({this.result, this.error});

  final String? result;
  final Object? error;
  final List<String> calls = [];

  @override
  Future<String?> export(String sourceFilePath) async {
    calls.add(sourceFilePath);
    if (error != null) throw error!;
    return result;
  }
}
