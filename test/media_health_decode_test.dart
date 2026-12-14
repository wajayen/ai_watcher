import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import '../test/fixtures.dart';
import 'media_library_test.dart' show FileRepository, ProcessMediaExecutor;

class CancellableHealthExecutor extends ProcessMediaExecutor {
  final started = Completer<void>(), stopped = Completer<void>();
  @override
  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  }) async {
    started.complete();
    await stopped.future;
    throw StateError('cancelled');
  }

  @override
  Future<void> cancel() async {
    if (!stopped.isCompleted) stopped.complete();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['healthy', 'corrupt', 'cancel']) {
    test('deep media health verifies decoded content: $mode', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      final root = await Directory.systemTemp.createTemp(
        'watcher-health-decode-',
      );
      final creator = ProcessMediaExecutor();
      final executor = mode == 'cancel' ? CancellableHealthExecutor() : creator;
      final library = MediaLibrary(
        FileRepository(root.path, [], []),
        store,
        executor: executor,
      );
      final file = File('${root.path}/clip.mp4');
      try {
        await creator.run([
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=160x90:rate=12',
          '-t',
          '2',
          '-c:v',
          'libx264',
          '-movflags',
          '+faststart',
          file.path,
        ]);
        final bytes = await file.readAsBytes();
        if (mode == 'corrupt') {
          var offset = -1;
          for (var i = 0; i < bytes.length - 4; i++) {
            if (ascii.decode(bytes.sublist(i, i + 4), allowInvalid: true) ==
                'mdat') {
              offset = i;
              break;
            }
          }
          expect(offset, greaterThan(0));
          bytes.fillRange(offset + 4, bytes.length, 0);
          await file.writeAsBytes(bytes);
        }
        final item = LocalMediaItem(
          id: 'one',
          drama: FixtureRepository.free,
          file: 'clip.mp4',
          kind: 'merged',
          episodes: [1],
          duration: 2,
          bytes: bytes.length,
          created: DateTime.now(),
        );
        await File('${root.path}/media-library.json').writeAsString(
          jsonEncode({
            'items': [item.toJson()],
          }),
        );
        final quick = await library.inspectHealth(deep: false);
        expect(quick.single.healthy, isTrue);
        expect(quick.single.decodeVerified, isFalse);
        if (mode == 'cancel') {
          final work = library.inspectHealth();
          final expected = expectLater(work, throwsA(isA<Exception>()));
          await (executor as CancellableHealthExecutor).started.future;
          await library.cancel();
          await expected;
          expect(library.busy, isFalse);
          expect(await file.exists(), isTrue);
        } else {
          final result = await library.inspectHealth();
          expect(
            result.single.state,
            mode == 'corrupt'
                ? MediaHealthState.invalid
                : MediaHealthState.healthy,
          );
          expect(result.single.decodeVerified, mode == 'healthy');
        }
      } finally {
        await library.close();
        library.dispose();
        store.dispose();
        await creator.cancel();
        await root.delete(recursive: true);
      }
    });
  }
}
