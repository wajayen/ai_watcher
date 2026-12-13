import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'media_library_test.dart' show FileRepository, ProcessMediaExecutor;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'health scan identifies missing, changed, invalid and duplicate exports; rebuild restores media',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      final root = await Directory.systemTemp.createTemp('watcher-health-');
      final executor = ProcessMediaExecutor();
      final source = '${root.path}/source.mp4';
      final jobs = [
        for (var i = 1; i <= 2; i++)
          DownloadJob(
            id: 'job-$i',
            drama: FixtureRepository.free,
            episode: Episode({'id': '$i', 'currentEpisode': i}, i),
            state: 'completed',
          ),
      ];
      final library = MediaLibrary(
        FileRepository(root.path, [source, source], jobs),
        store,
        executor: executor,
      );
      try {
        await executor.run([
          '-f',
          'lavfi',
          '-i',
          'color=c=red:s=160x90:r=25:d=1',
          '-c:v',
          'libx264',
          source,
        ]);
        await library.exportJobs(jobs);
        expect(
          (await library.inspectHealth()).every((row) => row.healthy),
          isTrue,
        );
        final first = library.items.first, second = library.items.last;
        await File(library.fileFor(first)).delete();
        await File(library.fileFor(second)).writeAsBytes([1, 2]);
        expect(
          (await library.inspectHealth()).map((row) => row.state).toSet(),
          {MediaHealthState.missing, MediaHealthState.changed},
        );
        expect(await library.repairExports([first.id, second.id]), 2);
        expect(
          (await library.inspectHealth()).every((row) => row.healthy),
          isTrue,
        );
        final current = library.items.first;
        await File(
          library.fileFor(current),
        ).writeAsBytes(List.filled(current.bytes, 0));
        expect(
          (await library.inspectHealth())
              .where((row) => row.item.id == current.id)
              .single
              .state,
          MediaHealthState.invalid,
        );
        await library.repairExports([current.id]);
        final index = File('${root.path}/media-library.json');
        final data = jsonDecode(await index.readAsString()) as Map;
        final rows = data['items'] as List;
        (rows.last as Map)['file'] = (rows.first as Map)['file'];
        await index.writeAsString(jsonEncode(data));
        expect(
          (await library.inspectHealth()).every(
            (row) => row.state == MediaHealthState.duplicate,
          ),
          isTrue,
        );
        await library.repairExports(library.items.map((item) => item.id));
        expect(
          (await library.inspectHealth()).every((row) => row.healthy),
          isTrue,
        );
        expect(await File(source).exists(), isTrue);
      } finally {
        await library.close();
        library.dispose();
        store.dispose();
        await executor.cancel();
        await root.delete(recursive: true);
      }
    },
  );
}
