import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/media_workspace.dart';

void main() {
  test(
    'large workspace scan yields to UI events and preserves completed files',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-workspace-benchmark-',
      );
      try {
        for (var start = 0; start < 5000; start += 100) {
          await Future.wait([
            for (var i = start; i < start + 100; i++)
              File('${root.path}/completed-$i.mp4').create(),
          ]);
        }
        final stale = await Directory(
          '${root.path}/.media-work-stale',
        ).create();
        await File('${stale.path}/temporary').writeAsString('synthetic');
        final baselineClock = Stopwatch()..start();
        final baselineHeartbeat = Completer<int>();
        Timer.run(
          () => baselineHeartbeat.complete(baselineClock.elapsedMicroseconds),
        );
        final baselineEntries = root.listSync(followLinks: false).length;
        final syncScanUs = baselineClock.elapsedMicroseconds;
        final syncDelayUs = await baselineHeartbeat.future;
        final asyncClock = Stopwatch()..start();
        final asyncHeartbeat = Completer<int>();
        var finished = false, heartbeatDuringScan = false;
        Timer.run(() {
          heartbeatDuringScan = !finished;
          asyncHeartbeat.complete(asyncClock.elapsedMicroseconds);
        });
        final result = await cleanMediaWorkspace(root, check: () {});
        finished = true;
        final asyncDelayUs = await asyncHeartbeat.future;
        expect(heartbeatDuringScan, isTrue);
        expect(result.scanned, baselineEntries);
        expect(result.removed, 1);
        expect(await File('${root.path}/completed-4999.mp4').exists(), isTrue);
        expect(await stale.exists(), isFalse);
        final report = {
          'schema': 1,
          'platform': Platform.operatingSystem,
          'entries': baselineEntries,
          'syncScanUs': syncScanUs,
          'syncUiEventDelayUs': syncDelayUs,
          'asyncScanUs': result.duration.inMicroseconds,
          'asyncUiEventDelayUs': asyncDelayUs,
          'removed': result.removed,
        };
        await File(
          'build/workspace-performance-0.5.31.json',
        ).writeAsString(jsonEncode(report));
        stdout.writeln(jsonEncode(report));
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'cancellation stops scanning without removing normal download directories',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-workspace-cancel-',
      );
      try {
        await Directory('${root.path}/completed-series').create();
        await expectLater(
          cleanMediaWorkspace(root, check: () => throw StateError('cancelled')),
          throwsStateError,
        );
        expect(
          await Directory('${root.path}/completed-series').exists(),
          isTrue,
        );
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
}
