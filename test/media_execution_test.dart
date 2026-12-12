import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/media_execution.dart';
import 'package:watcher/app_failure.dart';

void main() {
  Matcher failure(String code) =>
      throwsA(isA<AppFailure>().having((e) => e.code, 'code', code));
  const limits = MediaExecutionLimits(
    start: Duration(milliseconds: 40),
    idle: Duration(milliseconds: 40),
    total: Duration(seconds: 2),
  );
  test('invalid durations cannot leave the executor busy', () async {
    final supervisor = MediaExecutionSupervisor(
      start: (_, _) async => MediaExecutionTask(1, Future.value()),
      stop: (_) async {},
    );
    for (final duration in [double.nan, double.infinity, -1.0]) {
      await expectLater(
        supervisor.run([], duration: duration),
        failure('media_execution_duration'),
      );
      expect(supervisor.busy, isFalse);
    }
  });
  test(
    'start timeout stops a late handle and fences cleanup until completion',
    () async {
      final handle = Completer<MediaExecutionTask>(),
          result = Completer<void>();
      final stops = <int>[];
      final supervisor = MediaExecutionSupervisor(
        start: (_, _) => handle.future,
        stop: (id) async => stops.add(id),
        limits: limits,
      );
      await expectLater(
        supervisor.run([]),
        failure('media_execution_start_timeout'),
      );
      expect(supervisor.busy, isTrue);
      var settled = false;
      final drain = supervisor.settled.then((_) => settled = true);
      handle.complete(MediaExecutionTask(7, result.future));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(stops, contains(7));
      expect(settled, isFalse);
      result.complete();
      await drain;
      expect(supervisor.busy, isFalse);
    },
  );
  test(
    'idle timeout cancels its own session and permits retry after stopping',
    () async {
      final result = Completer<void>();
      final supervisor = MediaExecutionSupervisor(
        start: (_, _) async => MediaExecutionTask(8, result.future),
        stop: (_) async {
          if (!result.isCompleted) result.complete();
        },
        limits: limits,
      );
      await expectLater(supervisor.run([]), failure('media_execution_idle'));
      await supervisor.settled;
      expect(supervisor.busy, isFalse);
    },
  );
  test('total deadline applies even when progress continues', () async {
    final result = Completer<void>();
    Timer? timer;
    final supervisor = MediaExecutionSupervisor(
      start: (_, progress) async {
        var value = 0;
        timer = Timer.periodic(
          const Duration(milliseconds: 5),
          (_) => progress(Duration(seconds: ++value)),
        );
        return MediaExecutionTask(9, result.future);
      },
      stop: (_) async {
        result.complete();
      },
      limits: const MediaExecutionLimits(
        start: Duration(seconds: 1),
        idle: Duration(seconds: 1),
        total: Duration(milliseconds: 50),
      ),
    );
    try {
      await expectLater(supervisor.run([]), failure('media_execution_timeout'));
      await supervisor.settled;
    } finally {
      timer?.cancel();
    }
  });
  test('cancel before startup retires late native work', () async {
    final handle = Completer<MediaExecutionTask>(), result = Completer<void>();
    final stopped = <int>[];
    final supervisor = MediaExecutionSupervisor(
      start: (_, _) => handle.future,
      stop: (id) async {
        stopped.add(id);
        if (!result.isCompleted) result.complete();
      },
    );
    final running = supervisor.run([]);
    final checked = expectLater(running, failure('cancelled'));
    await supervisor.cancel();
    await checked;
    handle.complete(MediaExecutionTask(10, result.future));
    await supervisor.settled;
    expect(stopped, contains(10));
  });
  test(
    'unconfirmed cancellation blocks conflicting work and cleanup',
    () async {
      final result = Completer<void>();
      final supervisor = MediaExecutionSupervisor(
        start: (_, _) async => MediaExecutionTask(11, result.future),
        stop: (_) async => throw StateError('synthetic cancel failure'),
        limits: limits,
      );
      await expectLater(supervisor.run([]), failure('media_execution_idle'));
      await expectLater(supervisor.run([]), failure('media_execution_busy'));
      expect(supervisor.busy, isTrue);
      result.completeError(StateError('late native failure'));
      await supervisor.settled;
      expect(supervisor.busy, isFalse);
    },
  );
}
