import 'dart:async';
import 'app_failure.dart';
import 'app_diagnostics.dart';

class MediaExecutionTask {
  MediaExecutionTask(this.id, this.result);
  final int id;
  final Future<void> result;
}

typedef MediaExecutionStarter =
    Future<MediaExecutionTask> Function(List<String>, void Function(Duration));

class MediaExecutionLimits {
  const MediaExecutionLimits({
    this.start = const Duration(seconds: 45),
    this.idle = const Duration(minutes: 2),
    this.total = const Duration(hours: 24),
    this.cancel = const Duration(seconds: 5),
  });
  final Duration start, idle, total, cancel;
}

class MediaExecutionSupervisor {
  MediaExecutionSupervisor({
    required this.start,
    required this.stop,
    this.limits = const MediaExecutionLimits(),
  });
  final MediaExecutionStarter start;
  final Future<void> Function(int) stop;
  final MediaExecutionLimits limits;
  final _stops = <int, Future<void>>{};
  Future<void>? _drain;
  int? _session;
  int _generation = 0;
  bool _running = false;
  void Function(Object)? _abort;
  bool get busy => _running || _drain != null;
  Future<void> get settled => _drain ?? Future<void>.value();

  Future<void> _stop(int id) => _stops.putIfAbsent(
    id,
    () => Future<void>.sync(() => stop(id))
        .timeout(limits.cancel)
        .catchError((Object error) {
          AppDiagnostics.record(
            'media_cancel_unconfirmed',
            code: 'media_execution_cancel',
            message: error,
          );
        })
        .whenComplete(() {
          _stops.remove(id);
        }),
  );

  Future<void> cancel() async {
    _generation++;
    _abort?.call(AppFailure('已取消本機媒體處理', code: 'cancelled'));
    final id = _session;
    if (id != null) await _stop(id);
  }

  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  }) async {
    if (!duration.isFinite || duration < 0) {
      throw AppFailure('媒體時長無效，原始檔案已保留', code: 'media_execution_duration');
    }
    if (busy) {
      throw AppFailure('上一個媒體工作尚未停止，檔案已保留', code: 'media_execution_busy');
    }
    _running = true;
    final generation = _generation;
    final abortStart = Completer<MediaExecutionTask>();
    final abortRun = Completer<void>();
    abortStart.future.ignore();
    abortRun.future.ignore();
    Object? terminal;
    var ended = false, started = false;
    var lastTime = Duration.zero;
    Timer? idleTimer;
    void abort(Object error) {
      if (terminal != null || ended) return;
      terminal = error;
      abortStart.completeError(error);
      abortRun.completeError(error);
      AppDiagnostics.record('media_execution_stopped', message: error);
    }

    void armIdle() {
      idleTimer?.cancel();
      idleTimer = Timer(
        limits.idle,
        () => abort(
          AppFailure('媒體處理長時間沒有進度，正在停止工作並保留原始檔案', code: 'media_execution_idle'),
        ),
      );
    }

    _abort = abort;
    final startTimer = Timer(
      limits.start,
      () => abort(
        AppFailure('媒體工作啟動逾時，原始檔案已保留', code: 'media_execution_start_timeout'),
      ),
    );
    final inferred = duration > 0
        ? Duration(seconds: (duration * 20 + 60).ceil().clamp(900, 86400))
        : limits.total;
    final totalTimer = Timer(
      inferred < limits.total ? inferred : limits.total,
      () => abort(
        AppFailure('媒體處理超過等待上限，正在停止工作並保留原始檔案', code: 'media_execution_timeout'),
      ),
    );
    final starting = Future<MediaExecutionTask>.sync(
      () => start(arguments, (time) {
        if (ended || terminal != null || generation != _generation) return;
        if (time > lastTime) {
          lastTime = time;
          if (started) armIdle();
          if (duration > 0) {
            progress?.call((time.inMilliseconds / 1000 / duration).clamp(0, 1));
          }
        }
      }),
    );
    final tracked = starting
        .then((task) async {
          _session = task.id;
          task.result.ignore();
          if (ended || terminal != null || generation != _generation) {
            await _stop(task.id);
          }
          await task.result;
        })
        .then<void>((_) {}, onError: (Object _, StackTrace _) {});
    late final Future<void> drain;
    drain = tracked.whenComplete(() {
      if (identical(_drain, drain)) {
        _drain = null;
        _session = null;
      }
    });
    _drain = drain;
    try {
      final task = await Future.any([starting, abortStart.future]);
      startTimer.cancel();
      started = true;
      armIdle();
      await Future.any([task.result, abortRun.future]);
      if (generation != _generation) {
        throw AppFailure('已取消本機媒體處理', code: 'cancelled');
      }
    } catch (error) {
      terminal ??= error;
      final id = _session;
      if (id != null) await _stop(id);
      rethrow;
    } finally {
      ended = true;
      _running = false;
      _abort = null;
      startTimer.cancel();
      totalTimer.cancel();
      idleTimer?.cancel();
    }
  }
}
