import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/download_mp4_worker.dart';
import 'package:watcher/media_pipeline.dart';
import 'fixtures.dart';

class _GatedExecutor implements MediaExecutor {
  final gates = [Completer<void>(), Completer<void>()];
  final secondStarted = Completer<void>();
  int runs = 0;
  bool cancelledSecond = false;
  @override
  Future<MediaProbe> probe(String f, {String decryptionKey = ''}) async =>
      MediaProbe({
        'format': {'duration': '1'},
        'streams': [
          {'codec_type': 'video', 'codec_name': 'h264'},
        ],
      });
  @override
  Future<void> run(
    List<String> a, {
    double duration = 0,
    void Function(double)? progress,
  }) {
    final i = runs++;
    if (i == 1) secondStarted.complete();
    return gates[i].future;
  }

  @override
  Future<void> cancel() async {
    cancelledSecond = runs == 2;
    if (runs == 2 && !gates[1].isCompleted) gates[1].complete();
  }
}

class _GatedRepository extends FixtureRepository {
  final cancelStarted = Completer<void>(), cancelReturn = Completer<void>();
  int claims = 0, statuses = 0;
  @override
  bool get supportsDownloads => true;
  @override
  Future<Map<String, dynamic>> claimNextDownloadMP4() async {
    claims++;
    return {
      'id': 'job-$claims',
      'session': 'session-$claims',
      'input': 'unused',
      'output': 'unused',
      'recovering': true,
      'duration': 1,
    };
  }

  @override
  Future<Map<String, dynamic>> downloadMP4(
    String command, {
    required String id,
    String session = '',
  }) async {
    if (command == 'cancel') {
      if (!cancelStarted.isCompleted) cancelStarted.complete();
      await cancelReturn.future;
    }
    if (command == 'status') return {'active': ++statuses != 1};
    return command == 'commit' ? {'completed': true} : {'active': true};
  }
}

void main() {
  test(
    'waits for delayed cancellation before handing off the executor',
    () async {
      final r = _GatedRepository(), e = _GatedExecutor();
      final w = DownloadMP4Worker(
        r,
        executor: e,
        pollInterval: const Duration(milliseconds: 20),
      );
      final first = w.run();
      await r.cancelStarted.future.timeout(const Duration(seconds: 3));
      e.gates[0].complete();
      await Future<void>.delayed(Duration.zero);
      expect(w.run(), same(first));
      expect(r.claims, 1);
      r.cancelReturn.complete();
      await first;
      final second = w.run();
      await e.secondStarted.future.timeout(const Duration(seconds: 3));
      e.gates[1].complete();
      await second;
      expect(e.cancelledSecond, isFalse);
      await w.close();
    },
  );
}
