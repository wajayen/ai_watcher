import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'fixtures.dart';
import 'media_library_test.dart' show FileRepository, ProcessMediaExecutor;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in [
    'bad-row',
    'duplicate',
    'bad-metadata',
    'broken-json',
    'no-backup',
    'zero',
  ]) {
    test('media index recovery preserves original data: $mode', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      final root = await Directory.systemTemp.createTemp(
        'watcher-index-rescue-',
      );
      final library = MediaLibrary(
        FileRepository(root.path, [], []),
        store,
        executor: ProcessMediaExecutor(),
      );
      final media = File('${root.path}/clip.mp4');
      await media.writeAsBytes([1, 2, 3]);
      final item = LocalMediaItem(
        id: 'valid',
        drama: FixtureRepository.free,
        file: 'clip.mp4',
        kind: 'merged',
        episodes: [1],
        duration: 1,
        bytes: 3,
        created: DateTime.now(),
      );
      final index = File('${root.path}/media-library.json'),
          backup = File('${root.path}/media-library.last-good.json');
      final good = jsonEncode({
        'items': [item.toJson()],
      });
      var raw = good;
      if (mode == 'bad-row') {
        raw = jsonEncode({
          'items': [
            item.toJson(),
            {'file': '../outside'},
          ],
        });
      }
      if (mode == 'duplicate') {
        raw = jsonEncode({
          'items': [item.toJson(), item.toJson()],
        });
      }
      if (mode == 'bad-metadata') {
        raw = jsonEncode({
          'items': [item.toJson()],
          'skipped': [1],
          'showFolders': {'x': '../outside'},
          'specialNumbers': {'x': -1},
        });
      }
      if ({'broken-json', 'no-backup'}.contains(mode)) {
        raw = '{broken';
      }
      if (mode == 'zero') raw = '\u0000' * 100;
      await index.writeAsString(raw);
      if (mode != 'no-backup') await backup.writeAsString(good);
      try {
        await library.reload();
        expect(library.indexReadOnly, isTrue);
        expect(library.indexWarning, isNotEmpty);
        final rows = await library.inspectHealth(
          probeMedia: false,
          deep: false,
        );
        expect(rows.length, mode == 'no-backup' ? 0 : 1);
        expect(await media.exists(), isTrue);
        expect(await index.readAsString(), raw);
        if (mode == 'no-backup') {
          expect(library.canRepairMediaIndex, isFalse);
          await expectLater(
            library.repairMediaIndex(),
            throwsA(isA<Exception>()),
          );
        } else {
          await expectLater(
            library.remove(library.items.single),
            throwsA(isA<Exception>()),
          );
          expect(await media.exists(), isTrue);
          await library.repairMediaIndex();
          expect(library.indexReadOnly, isFalse);
          expect(library.items, hasLength(1));
          final preserved = await root
              .list()
              .where((entry) => entry.path.contains('media-library.damaged-'))
              .toList();
          expect(preserved, hasLength(1));
          expect(await File(preserved.single.path).readAsString(), raw);
          expect(
            jsonDecode(await backup.readAsString()),
            jsonDecode(await index.readAsString()),
          );
          await library.reload();
          expect(library.indexReadOnly, isFalse);
        }
      } finally {
        await library.close();
        library.dispose();
        store.dispose();
        await root.delete(recursive: true);
      }
    });
  }
}
