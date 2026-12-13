import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'package:watcher/models.dart';
import 'media_library_test.dart' show FileRepository, ProcessMediaExecutor;

class ReviewRepository extends FileRepository {
  ReviewRepository(super.root, super.files, super.jobs);
  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async =>
      PlaybackPlan(url: files[episode.id == 'chapter-a' ? 0 : 1], local: true);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('same-number episode exports have independent durable paths', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    final root = await Directory.systemTemp.createTemp(
      'watcher-review-export-',
    );
    final executor = ProcessMediaExecutor();
    MediaLibrary? library;
    try {
      final files = <String>[];
      for (final color in ['red', 'blue']) {
        final file = '${root.path}/$color.mp4';
        await executor.run([
          '-f',
          'lavfi',
          '-i',
          'color=c=$color:s=160x90:r=25:d=1',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:duration=1',
          '-c:v',
          'libx264',
          '-c:a',
          'aac',
          file,
        ]);
        files.add(file);
      }
      const drama = Drama(
        id: 'hongguo:review',
        source: 'hongguo',
        title: 'Synthetic review',
        episodes: 2,
      );
      final jobs = [
        for (final id in ['a', 'b'])
          DownloadJob(
            id: 'job-$id',
            drama: drama,
            episode: Episode({'id': 'chapter-$id', 'currentEpisode': 1}, 1),
            state: 'completed',
          ),
      ];
      library = MediaLibrary(
        ReviewRepository(root.path, files, jobs),
        store,
        executor: executor,
      );
      await library.exportJobs(jobs);
      expect(library.items, hasLength(2));
      expect(library.items.map((item) => item.file).toSet(), hasLength(2));
      final paths = library.items.map((item) => item.file).toSet();
      await library.reload();
      await library.exportJobs(jobs);
      expect(library.items.map((item) => item.file).toSet(), paths);
      final second = library.items.last;
      await library.remove(library.items.first);
      expect(library.items, hasLength(1));
      expect(await File(library.fileFor(second)).exists(), isTrue);
      final indexFile = File('${root.path}/media-library.json');
      final index = jsonDecode(await indexFile.readAsString()) as Map;
      index['items'] = [
        second.toJson(),
        {
          ...second.toJson(),
          'id': second.id == 'export-job-a' ? 'export-job-b' : 'export-job-a',
          'jobId': second.jobId == 'job-a' ? 'job-b' : 'job-a',
        },
      ];
      await indexFile.writeAsString(jsonEncode(index), flush: true);
      await library.reload();
      expect(library.items.every((item) => item.sourceVersion.isEmpty), isTrue);
      await library.remove(library.items.first);
      expect(
        await File(library.fileFor(library.items.single)).exists(),
        isTrue,
      );
      await library.exportJobs(jobs);
      expect(library.items.map((item) => item.file).toSet(), hasLength(2));

      expect(
        await File(
          library.fileFor(second).replaceAll('.mkv', '.nfo'),
        ).readAsString(),
        contains(
          '<episode>${exportEpisodeNumber(library.fileFor(second))}</episode>',
        ),
      );
    } finally {
      await library?.close();
      library?.dispose();
      store.dispose();
      await executor.cancel();
      await root.delete(recursive: true);
    }
  });
}
