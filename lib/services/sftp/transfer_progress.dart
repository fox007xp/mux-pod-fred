/// 表示传输进度的通用数据结构。
///
/// #40（下载）与 #41（上传）共用的进度数据基准组件。速度计算由 [TransferSpeedEma] 负责，
/// 取消通过 [TransferCancelToken] / [TransferCancelledException] 实现。
/// （接上句）。
library;

/// 单次传输的进度数据。
///
/// - [doneBytes]：已传输字节数（累计）
/// - [totalBytes]：总字节数；≤0 表示「大小未知」（UI 只显示速度）
/// - [bytesPerSec]：最近一次传输速度（B/s），由 [TransferSpeedEma] 更新
class TransferProgress {
  final int doneBytes;
  final int totalBytes;
  final double bytesPerSec;

  const TransferProgress({
    required this.doneBytes,
    required this.totalBytes,
    this.bytesPerSec = 0,
  });

  /// 0.0〜1.0 的进度比例；totalBytes ≤0（大小未知）时返回 null。
  ///
  /// 因 `LinearProgressIndicator(value:)` 要求 0-1 区间，以本 getter 为准（C-12）；
  /// [percent] 作为另一 getter 提供 0-100 区间值。
  double? get fraction => totalBytes > 0 ? doneBytes / totalBytes : null;

  /// 0〜100 的进度百分比；大小未知时返回 null。
  int? get percent => fraction == null ? null : (fraction! * 100).round();

  TransferProgress copyWith({
    int? doneBytes,
    int? totalBytes,
    double? bytesPerSec,
  }) {
    return TransferProgress(
      doneBytes: doneBytes ?? this.doneBytes,
      totalBytes: totalBytes ?? this.totalBytes,
      bytesPerSec: bytesPerSec ?? this.bytesPerSec,
    );
  }

  /// 作为进度管理的基本构造方式，由累计字节数创建实例。
  ///
  /// [TransferSpeedEma] 的速度计算直接传入此构建方式中的 doneBytes
  /// （不使用 [fromFraction]）。
  factory TransferProgress.fromBytes(
    int doneBytes, {
    required int totalBytes,
    double bytesPerSec = 0,
  }) {
    return TransferProgress(
      doneBytes: doneBytes,
      totalBytes: totalBytes,
      bytesPerSec: bytesPerSec,
    );
  }

  /// 仅限 UI 展示使用：从进度比例（0.0〜1.0）构造 TransferProgress。
  ///
  /// 由于无法从 totalBytes 未知的 fraction 还原真实的累计 doneBytes，
  /// **严禁用于 EMA 速度计算**（Ch-4）。仅保证在展示上大致按千分比整数比例复现 [fraction]。
  /// （接上句）。
  factory TransferProgress.fromFraction(
    double fraction, {
    double bytesPerSec = 0,
  }) {
    final f = fraction.clamp(0.0, 1.0);
    return TransferProgress(
      doneBytes: (f * 1000).round(),
      totalBytes: 1000,
      bytesPerSec: bytesPerSec,
    );
  }

  @override
  String toString() =>
      'TransferProgress($doneBytes/$totalBytes bytes, ${bytesPerSec.toStringAsFixed(1)} B/s)';
}

/// 传输速度的指数移动平均（EMA）。
///
/// 通过 α 调节历史数据权重（默认 α=0.3）。本类定位为「每次采样独立计算」
/// 纯计算，**100ms 节流由传输任务层（#40/#41）负责**（R12）。
class TransferSpeedEma {
  /// 平滑系数（0 < alpha < 1），数值越大越看重最近的速度。
  final double alpha;

  /// 测试用时钟注入；为 null 时使用 [DateTime.now]。
  final DateTime Function()? clock;

  int? _lastDoneBytes;
  DateTime? _lastTime;
  double _speed = 0;

  TransferSpeedEma({this.alpha = 0.3, this.clock});

  DateTime _now() => clock?.call() ?? DateTime.now();

  /// 按累计字节数 [doneBytes] 更新速度，并返回当前速度（B/s）。
  ///
  /// 契約（C-4）:
  /// - 参数必须是**累计 doneBytes**（内部自行计算与上次值的差值）
  /// - 应在**经过 100ms 节流后的采样**时调用（节流由传输任务层负责）
  /// - 首次调用尚无速度，返回 **0**
  double update(int doneBytes, {DateTime? now}) {
    final t = now ?? _now();
    if (_lastDoneBytes == null || _lastTime == null) {
      _lastDoneBytes = doneBytes;
      _lastTime = t;
      _speed = 0;
      return _speed;
    }
    final dtSeconds = t.difference(_lastTime!).inMilliseconds / 1000.0;
    final deltaBytes = doneBytes - _lastDoneBytes!;
    _lastDoneBytes = doneBytes;
    _lastTime = t;
    if (dtSeconds <= 0 || deltaBytes < 0) {
      // 时间间隔为零或倒退时视为速度为 0。
      _speed = 0;
      return _speed;
    }
    final instant = deltaBytes / dtSeconds;
    // 首个真实采样（_speed==0）直接采用瞬时速率，之后用 EMA 平滑。
    _speed = _speed == 0 ? instant : (alpha * instant) + (1 - alpha) * _speed;
    return _speed;
  }

  /// 重置速度计算状态（下一次 update 视为首次采样并返回 0）。
  void reset() {
    _lastDoneBytes = null;
    _lastTime = null;
    _speed = 0;
  }
}

/// 表示传输已取消的通用异常类。
class TransferCancelledException implements Exception {
  final String message;

  const TransferCancelledException([this.message = 'Transfer cancelled']);

  @override
  String toString() => 'TransferCancelledException: $message';
}

/// 表示取消请求的通用令牌。
///
/// 取消的具体执行（删除部分文件等）按方向（上传走 `sftp.remove`，下载删除本地文件）由各自 Issue 实现；
/// 此处仅统一抽象取消请求的传递（L-4）。
class TransferCancelToken {
  bool _isCancelled = false;

  bool get isCancelled => _isCancelled;

  void cancel() => _isCancelled = true;
}
