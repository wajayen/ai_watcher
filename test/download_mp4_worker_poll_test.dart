import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/download_mp4_worker.dart';
import 'package:watcher/media_pipeline.dart';
import 'fixtures.dart';

class _FakeExecutor implements MediaExecutor {
  _FakeExecutor({required this.onRun});
  final Future<void> Function() onRun;
  bool cancelled = false;

  @override
  Future<MediaProbe> probe(String file, {String decryptionKey = ''}) async =>
      MediaProbe({
        'format': {'duration': '3.0'},
        'streams': [
          {
            'codec_type': 'video',
            'codec_name': 'h264',
            'width': 160,
            'height': 90,
          },
          {'codec_type': 'audio', 'codec_name': 'aac'},
        ],
      });

  @override
  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  }) => onRun();

  @override
  Future<void> cancel() async {
    cancelled = true;
  }
}

class _PollRepository extends FixtureRepository {
  _PollRepository(this.file, this.statusHandler);
  final String file;
  final Future<Map<String, dynamic>> Function(int attempt) statusHandler;
  final commands = <String>[];
  int statusAttempts = 0;

  @override
  bool get supportsDownloads => true;

  @override
  Future<Map<String, dynamic>> claimNextDownloadMP4() async => {
    'id': 'poll-job',
    'session': 'poll-session',
    'input': file,
    'output': file,
    'verifyInput': file,
    'duration': 3,
    'recovering': true,
  };

  @override
  Future<Map<String, dynamic>> downloadMP4(
    String command, {
    required String id,
    String session = '',
  }) async {
    commands.add(command);
    if (command == 'status') {
      return statusHandler(++statusAttempts);
    }
    return command == 'commit' ? {'completed': true} : {'active': true};
  }
}

void main() {
  test(
    'tolerates transient status poll failures and resets counter on success',
    () async {
      final dir = await Directory.systemTemp.createTemp('watcher-poll-');
      try {
        final file = File('${dir.path}/test.mp4')
          ..writeAsBytesSync(List.filled(64, 1));
        final gate = Completer<void>();
        final repo = _PollRepository(file.path, (attempt) async {
          if (attempt == 1 || attempt == 2 || attempt == 4) {
            throw TimeoutException('transient');
          }
          if (attempt >= 5 && !gate.isCompleted) {
            gate.complete();
          }
          return {'active': true};
        });
        final executor = _FakeExecutor(onRun: () => gate.future);
        await DownloadMP4Worker(
          repo,
          executor: executor,
          pollInterval: const Duration(milliseconds: 20),
        ).run();
        expect(executor.cancelled, isFalse);
        expect(repo.commands.contains('commit'), isTrue);
        expect(repo.statusAttempts, greaterThanOrEqualTo(5));
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );

  test('cancels job after three consecutive status poll failures', () async {
    final dir = await Directory.systemTemp.createTemp('watcher-poll-fail-');
    try {
      final file = File('${dir.path}/test.mp4')
        ..writeAsBytesSync(List.filled(64, 1));
      final gate = Completer<void>();
      final repo = _PollRepository(file.path, (attempt) async {
        throw TimeoutException('persistent');
      });
      late final _FakeExecutor executor;
      executor = _FakeExecutor(
        onRun: () async {
          while (!executor.cancelled) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          if (!gate.isCompleted) gate.complete();
        },
      );
      await DownloadMP4Worker(
        repo,
        executor: executor,
        pollInterval: const Duration(milliseconds: 15),
      ).run();
      expect(executor.cancelled, isTrue);
      expect(repo.commands.contains('commit'), isFalse);
      expect(repo.statusAttempts, greaterThanOrEqualTo(3));
    } finally {
      await dir.delete(recursive: true);
    }
  });
}
