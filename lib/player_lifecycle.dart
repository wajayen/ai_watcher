import 'app_shutdown.dart';

class PlayerLifecycle {
  PlayerLifecycle({
    required this.begin,
    required this.saveProgress,
    required this.pause,
    required this.closePreparation,
    required this.waitSettings,
    required this.markStopped,
    required this.disposePlayer,
    required this.releaseSessions,
    void Function(String)? onStage,
  }) : _steps = ShutdownSteps(onStage: onStage);
  final void Function() begin, markStopped;
  final Future<void> Function() saveProgress,
      pause,
      closePreparation,
      waitSettings,
      disposePlayer,
      releaseSessions;
  final ShutdownSteps _steps;
  Future<void>? _closing;
  bool _disposed = false;
  Future<void> close() =>
      _closing ??= _drain().catchError((Object error, StackTrace stack) {
        _closing = null;
        Error.throwWithStackTrace(error, stack);
      });
  Future<void> _drain() async {
    begin();
    final cleanup = CleanupBatch();
    await cleanup.attempt(
      '保存觀看進度',
      () => _steps.run('progress', '正在保存觀看進度', saveProgress),
    );
    if (!_disposed) {
      await cleanup.attempt(
        '暫停播放器',
        () => _steps.run('pause', '正在暫停播放器', pause),
      );
      final prepared = await cleanup.attempt('取消播放準備', closePreparation);
      final settings = await cleanup.attempt(
        '等待播放設定',
        () => _steps.run('settings', '正在等待播放速度設定', waitSettings),
      );
      if (prepared && settings) {
        markStopped();
        _disposed = await cleanup.attempt(
          '釋放播放器',
          () => _steps.run('player', '正在釋放播放器', disposePlayer),
        );
      }
    }
    if (_disposed) {
      await cleanup.attempt(
        '回收播放會話',
        () => _steps.run('session', '正在回收播放會話', releaseSessions),
      );
    }
    cleanup.check();
  }
}
