import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'fixtures.dart';
import 'media_library_test.dart' show FileRepository, ProcessMediaExecutor;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'Windows case aliases are detected and shared media survives removal',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      final directory = await Directory.systemTemp.createTemp(
        'watcher-media-path-',
      );
      final library = MediaLibrary(
        FileRepository(directory.path, [], []),
        store,
        executor: ProcessMediaExecutor(),
      );
      try {
        final file = await File(
          path.join(directory.path, 'Clip.mp4'),
        ).writeAsBytes([1, 2, 3]);
        final alias = File(path.join(directory.path, 'clip.mp4'));
        final sameFile = await alias.exists();
        if (!sameFile) await alias.writeAsBytes([4, 5, 6]);
        final records = [
          for (final (id, file) in [
            ('upper', 'Clip.mp4'),
            ('lower', 'clip.mp4'),
          ])
            LocalMediaItem(
              id: id,
              drama: FixtureRepository.free,
              file: file,
              kind: 'merged',
              episodes: [1],
              duration: 1,
              bytes: 3,
              created: DateTime.now(),
            ),
        ];
        await File(
          path.join(directory.path, 'media-library.json'),
        ).writeAsString(
          jsonEncode({'items': records.map((item) => item.toJson()).toList()}),
        );
        final result = await library.inspectHealth(
          probeMedia: false,
          deep: false,
        );
        expect(result.map((row) => row.state).toSet(), {
          sameFile ? MediaHealthState.duplicate : MediaHealthState.healthy,
        });
        await library.remove(records.first);
        expect(await file.exists(), sameFile);
        expect(await alias.readAsBytes(), sameFile ? [1, 2, 3] : [4, 5, 6]);
        expect(library.items.single.id, 'lower');
      } finally {
        await library.close();
        library.dispose();
        store.dispose();
        await directory.delete(recursive: true);
      }
    },
    skip: !Platform.isWindows,
  );
}
