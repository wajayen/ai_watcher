import 'dart:async';
import 'dart:io';
import 'app_repository.dart';
import 'app_diagnostics.dart';
import 'media_pipeline.dart';

class DownloadMP4Worker {
  DownloadMP4Worker(this.repository, {MediaExecutor? executor})
    : executor = executor ?? FFmpegExecutor();
  final AppRepository repository;
  final MediaExecutor executor;
  Future<void>? _running;
  bool _closed = false, _cancelled = false, _committing = false;
  String? _session, _jobID;
  double _progress = 0;
  bool get busy => _running != null;
  Future<void> run() => _running ??= _run().whenComplete(() => _running = null);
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
    var checking = false, failed = false, uncertain = false;
    final timer = Timer.periodic(const Duration(seconds: 2), (_) async {
      if (checking || _committing || _session != session) return;
      checking = true;
      try {
        try {
          await repository.reportDownloadMP4Progress(id, session, _progress);
        } catch (error) {
          AppDiagnostics.record('download_mp4_progress_failed', message: error);
        }
        final status = await repository.downloadMP4(
          'status',
          id: id,
          session: session,
        );
        if (_session == session &&
            status['active'] != true &&
            status['completed'] != true) {
          await cancel();
        }
      } catch (_) {
        if (_session == session) await cancel();
      } finally {
        checking = false;
      }
    });
    try {
      _check();
      if (plan['recovering'] != true) {
        final options = <String>[
          if (key.isNotEmpty) ...['-decryption_key', key],
          if (input.toLowerCase().endsWith('.m3u8')) ...[
            '-allowed_extensions',
            'ALL',
            '-extension_picky',
            '0',
          ],
          '-i',
          input,
          '-map',
          '0:v:0',
          '-map',
          '0:a:0?',
        ];
        Future<void> encode(List<String> codecs) => executor.run(
          [
            ...options,
            ...codecs,
            '-map_metadata',
            '-1',
            '-avoid_negative_ts',
            'make_zero',
            '-movflags',
            '+faststart',
            '-f',
            'mp4',
            output,
          ],
          duration: expected,
          progress: (value) => _progress = value,
        );
        MediaProbe? probe;
        try {
          await encode(['-c', 'copy']);
          _check();
          probe = await executor.probe(output);
        } catch (_) {
          _check();
        }
        if (probe == null ||
            !{'h264', 'hevc'}.contains(probe.videoCodec) ||
            probe.hasAudio && probe.audio['codec_name'] != 'aac') {
          await encode([
            '-c:v',
            probe != null && {'h264', 'hevc'}.contains(probe.videoCodec)
                ? 'copy'
                : 'libx264',
            if (probe == null ||
                !{'h264', 'hevc'}.contains(probe.videoCodec)) ...[
              '-preset',
              'veryfast',
              '-crf',
              '20',
              '-pix_fmt',
              'yuv420p',
            ],
            '-c:a',
            'aac',
            '-b:a',
            '192k',
          ]);
          _check();
          probe = await executor.probe(output);
        }
        _check();
        verifyMediaDuration(probe, expected);
        if ((await File(output).length()) < 32) throw AppFailure('MP4 成品不完整');
        await executor.run([
          '-i',
          output,
          '-map',
          '0:v:0',
          '-frames:v',
          '1',
          '-f',
          'null',
          '-',
        ]);
      }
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
      AppDiagnostics.record('download_mp4_failed', message: error);
    } finally {
      timer.cancel();
      _session = null;
      _jobID = null;
      _committing = false;
      try {
        await repository.downloadMP4(
          uncertain
              ? 'defer'
              : failed
              ? 'fail'
              : 'release',
          id: id,
          session: session,
        );
      } catch (error) {
        AppDiagnostics.record('download_mp4_release_failed', message: error);
      }
    }
  }

  Future<void> cancel() async {
    _cancelled = true;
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
