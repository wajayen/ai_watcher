import 'dart:async';
import 'dart:io';
import 'app_repository.dart';
import 'app_diagnostics.dart';
import 'media_pipeline.dart';
import 'download_media_policy.dart';

class DownloadMP4Worker {
  DownloadMP4Worker(
    this.repository, {
    MediaExecutor? executor,
    this.pollInterval = const Duration(seconds: 2),
  }) : executor = executor ?? FFmpegExecutor();
  final AppRepository repository;
  final MediaExecutor executor;
  final Duration pollInterval;
  Future<void>? _running, _cancelling;
  bool _closed = false, _cancelled = false, _committing = false;
  String? _session, _jobID;
  double _progress = 0;
  String _phase = '封裝';
  bool get busy => _running != null;
  Future<void> run() => _running ??= _run().whenComplete(() async {
    final cancellation = _cancelling;
    if (cancellation != null) await cancellation;
    _cancelling = null;
    _running = null;
  });
  void _check() {
    if (_closed || _cancelled) throw AppFailure('下載後製已停止', code: 'cancelled');
  }

  Future<void> _run() async {
    if (_closed || !repository.supportsDownloads) return;
    _cancelled = false;
    _check();
    final plan = await repository.claimNextDownloadMP4();
    final id = plan['id'] as String?, session = plan['session'] as String?;
    if (id == null || session == null) return;
    final input = plan['input'] as String, output = plan['output'] as String;
    final key = plan['decryptionKey'] as String? ?? '';
    final expected = (plan['duration'] as num?)?.toDouble() ?? 0;
    _session = session;
    _jobID = id;
    _progress = 0;
    _phase = '封裝';
    String failureMessage = '後製未完成，原始下載已保留';
    Future<void>? polling;
    var failed = false, uncertain = false;
    var statusFailures = 0;
    const maxStatusFailures = 3;
    bool canPoll() => !_cancelled && !_committing && _session == session;
    Future<void> poll() async {
      try {
        try {
          await repository.reportDownloadMP4Progress(
            id,
            session,
            _progress,
            phase: _phase,
          );
        } catch (error) {
          AppDiagnostics.record('download_mp4_progress_failed', message: error);
        }
        if (!canPoll()) return;
        final status = await repository.downloadMP4(
          'status',
          id: id,
          session: session,
        );
        statusFailures = 0;
        if (canPoll() &&
            status['active'] != true &&
            status['completed'] != true) {
          await cancel();
        }
      } catch (error) {
        statusFailures++;
        AppDiagnostics.record(
          'download_mp4_status_poll_failed',
          message: error,
          metrics: {'failures': statusFailures},
        );
        if (statusFailures >= maxStatusFailures && canPoll()) {
          await cancel();
        }
      }
    }

    final timer = Timer.periodic(pollInterval, (_) {
      if (polling != null || !canPoll()) return;
      polling = poll().whenComplete(() => polling = null);
    });
    try {
      _check();
      if (plan['recovering'] != true) {
        final policy = DownloadMediaPolicy(
          await executor.probe(input, decryptionKey: key),
        );
        _check();
        _phase = policy.phase;
        await executor.run(
          policy.arguments(input, output, key),
          duration: expected,
          progress: (value) => _progress = value,
        );
        _check();
        final probe = await executor.probe(output);
        policy.verify(probe);
        _check();
        verifyMediaDuration(probe, expected);
        if ((await File(output).length()) < 32) throw AppFailure('MP4 成品不完整');
      }
      _check();
      final verificationInput = plan['verifyInput'] as String? ?? output;
      final verifiedProbe = await executor.probe(verificationInput);
      verifyMediaDuration(verifiedProbe, expected);
      _phase = '完整解碼驗證';
      _progress = 0;
      await executor.run(
        mediaDecodeArguments(verificationInput),
        duration: verifiedProbe.duration,
        progress: (value) => _progress = value,
      );
      _check();
      _committing = true;
      final committing = Stopwatch()..start();
      const deadline = Duration(minutes: 15);
      var unknownResults = 0;
      while (true) {
        _check();
        final remaining = deadline - committing.elapsed;
        if (remaining <= Duration.zero) {
          uncertain = true;
          throw AppFailure('後製提交等待逾時，請核對結果後重試', code: 'result_uncertain');
        }
        try {
          final result = await repository
              .downloadMP4('commit', id: id, session: session)
              .timeout(remaining);
          if (result['completed'] == true) break;
          unknownResults = 0;
          if (result['pending'] != true) {
            throw AppFailure('MP4 提交尚未確認', code: 'result_uncertain');
          }
        } catch (error) {
          _check();
          Map<String, dynamic>? status;
          try {
            status = await repository
                .downloadMP4('status', id: id, session: session)
                .timeout(const Duration(seconds: 5));
          } catch (_) {}
          if (status == null) {
            unknownResults++;
            if (unknownResults >= 3) {
              uncertain = true;
              throw AppFailure('連續無法核對後製提交結果，請稍後重試', code: 'result_uncertain');
            }
          } else {
            unknownResults = 0;
          }
          if (status?['completed'] == true) break;
          if (status != null &&
              status['pending'] != true &&
              await File(output).exists()) {
            rethrow;
          }
          if (status != null &&
              status['active'] != true &&
              status['pending'] != true) {
            rethrow;
          }
        }
        await Future<void>.delayed(
          Duration(seconds: (2 * (unknownResults + 1)).clamp(2, 10)),
        );
      }
      AppDiagnostics.record('download_mp4_complete');
    } catch (error) {
      failed = !uncertain && !_cancelled && !_closed;
      if (error is AppFailure) {
        failureMessage = error.message;
      }
      AppDiagnostics.record('download_mp4_failed', message: error);
    } finally {
      timer.cancel();
      _committing = true;
      await polling;
      await _cancelling;
      if (executor is FFmpegExecutor &&
          (executor as FFmpegExecutor).pendingExecution) {
        _phase = '等待原生工作停止';
        try {
          await repository.reportDownloadMP4Progress(
            id,
            session,
            _progress,
            phase: _phase,
          );
        } catch (_) {}
      }
      await waitForMediaTasks(executor);
      _session = null;
      _jobID = null;
      _committing = false;
      try {
        if (failed) {
          await repository.failDownloadMP4(id, session, failureMessage);
        } else {
          await repository.downloadMP4(
            uncertain ? 'defer' : 'release',
            id: id,
            session: session,
          );
        }
      } catch (error) {
        AppDiagnostics.record('download_mp4_release_failed', message: error);
      }
    }
  }

  Future<void> cancel() {
    if (_running == null) return Future<void>.value();
    _cancelled = true;
    return _cancelling ??= _cancelCurrent();
  }

  Future<void> _cancelCurrent() async {
    final id = _jobID, session = _session;
    if (id != null && session != null) {
      try {
        await repository.downloadMP4('cancel', id: id, session: session);
      } catch (error) {
        AppDiagnostics.record(
          'download_mp4_verify_cancel_failed',
          message: error,
        );
      }
    }
    try {
      await executor.cancel();
    } catch (error) {
      AppDiagnostics.record('download_mp4_cancel_failed', message: error);
    }
  }

  Future<void> close() async {
    _closed = true;
    await cancel();
    await _running;
  }
}
