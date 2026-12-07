import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/background_task_lifecycle.dart';
import 'package:watcher/local_database.dart';

void exitWorker((String, SendPort) input) {
  final commands = ReceivePort();
  input.$2.send([true, commands.sendPort]);
  commands.listen((_) => Isolate.exit());
}

void silentCommitWorker((String, SendPort) input) {
  final commands = ReceivePort();
  input.$2.send([true, commands.sendPort]);
  commands.listen((message) {
    final operation = (message as (String, Map<String, Object?>?, SendPort)).$1;
    if (operation == 'commit') {
      File(input.$1).writeAsStringSync('commit\n', mode: FileMode.append);
    }
  });
}

void crashWorker((String, SendPort) input) {
  final commands = ReceivePort();
  input.$2.send([true, commands.sendPort]);
  commands.listen((_) => throw StateError('synthetic worker crash'));
}

void main() {
  test(
    'worker exit fails every outstanding request and rejects reuse',
    () async {
      final database = await LocalDatabase.openWithWorkerForTesting(
        '',
        exitWorker,
      );
      try {
        await Future.wait([
          expectLater(database.readValues(), throwsStateError),
          expectLater(database.readValues(), throwsStateError),
        ]).timeout(const Duration(seconds: 3));
        await expectLater(database.readValues(), throwsStateError);
      } finally {
        await database.close();
        await database.close();
      }
    },
  );

  test(
    'worker crash reports failure without leaving requests pending',
    () async {
      final database = await LocalDatabase.openWithWorkerForTesting(
        '',
        crashWorker,
      );
      try {
        await expectLater(
          database.readValues(),
          throwsStateError,
        ).timeout(const Duration(seconds: 3));
      } finally {
        await database.close();
      }
    },
  );

  test(
    'lost commit acknowledgement never replays an uncertain write',
    () async {
      final directory = await Directory.systemTemp.createTemp('watcher-fault-');
      final file = File('${directory.path}/commits');
      final database = await LocalDatabase.openWithWorkerForTesting(
        file.path,
        silentCommitWorker,
        requestTimeout: const Duration(milliseconds: 250),
      );
      try {
        await expectLater(
          database.commit({'value': 'first'}),
          throwsStateError,
        );
        await expectLater(
          database.commit({'value': 'second'}),
          throwsStateError,
        );
        expect(await file.readAsLines(), ['commit']);
      } finally {
        await database.close();
        await directory.delete(recursive: true);
      }
    },
  );

  test(
    'stop during startup waits for ownership and releases exactly once',
    () async {
      final initialized = Completer<void>();
      final released = Completer<void>();
      final releaseStarted = Completer<void>();
      final events = <String>[];
      final lifecycle = BackgroundTaskLifecycle(
        initialize: () async {
          events.add('open');
          await initialized.future;
          events.add('ready');
        },
        process: () async => events.add('update'),
        release: (timeout) async {
          events.add('release:$timeout');
          releaseStarted.complete();
          await released.future;
        },
      );
      final start = lifecycle.start();
      final stop = lifecycle.stop(isTimeout: true);
      expect(identical(stop, lifecycle.stop()), isTrue);
      await lifecycle.update();
      expect(events, ['open']);
      initialized.complete();
      await start;
      await releaseStarted.future;
      expect(events, ['open', 'ready', 'release:true']);
      released.complete();
      await stop;
      await lifecycle.start();
      expect(events, ['open', 'ready', 'release:true']);
    },
  );

  test(
    'updates coalesce and stop drains the running update before release',
    () async {
      final processing = Completer<void>();
      final events = <String>[];
      final lifecycle = BackgroundTaskLifecycle(
        initialize: () async {},
        process: () async {
          events.add('update');
          await processing.future;
        },
        release: (_) async => events.add('release'),
      );
      final start = lifecycle.start();
      await Future<void>.delayed(Duration.zero);
      final update = lifecycle.update();
      expect(identical(update, lifecycle.update()), isTrue);
      final stop = lifecycle.stop();
      expect(events, ['update']);
      processing.complete();
      await Future.wait([start, update, stop]);
      expect(events, ['update', 'release']);
    },
  );

  test(
    'failed startup still releases and a replacement lifecycle starts',
    () async {
      var releases = 0;
      final failed = BackgroundTaskLifecycle(
        initialize: () async => throw StateError('synthetic startup failure'),
        process: () async => fail('failed startup must not process'),
        release: (_) async => releases++,
      );
      await expectLater(failed.start(), throwsStateError);
      await failed.stop();
      var updates = 0;
      final replacement = BackgroundTaskLifecycle(
        initialize: () async {},
        process: () async => updates++,
        release: (_) async => releases++,
      );
      await replacement.start();
      await replacement.stop();
      expect(updates, 1);
      expect(releases, 2);
    },
  );

  test('failed update still permits cleanup', () async {
    var releases = 0;
    final lifecycle = BackgroundTaskLifecycle(
      initialize: () async {},
      process: () async => throw StateError('synthetic update failure'),
      release: (_) async => releases++,
    );
    await expectLater(lifecycle.start(), throwsStateError);
    await lifecycle.stop();
    expect(releases, 1);
  });
}
