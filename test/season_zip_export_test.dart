import 'dart:io';
import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'package:watcher/models.dart';
import 'media_library_test.dart' show FileRepository;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('packSeasonZip bundles completed episodes in episode order', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    final root = await Directory.systemTemp.createTemp('watcher-season-zip-');
    MediaLibrary? library;
    try {
      const drama = Drama(
        id: 'hongguo:season-zip',
        source: 'hongguo',
        title: 'Season Zip Probe',
        episodes: 2,
      );
      final files = <String>[];
      final jobs = <DownloadJob>[];
      for (final number in [1, 2]) {
        final file = '${root.path}/ep$number.mp4';
        await File(file).writeAsBytes(List.filled(4096, number), flush: true);
        files.add(file);
        jobs.add(
          DownloadJob(
            id: 'job-$number',
            drama: drama,
            episode: Episode({
              'id': 'chapter-$number',
              'currentEpisode': number,
            }, number),
            state: 'completed',
            file: file,
          ),
        );
      }
      jobs.add(
        DownloadJob(
          id: 'job-3',
          drama: drama,
          episode: Episode({'id': 'chapter-3', 'currentEpisode': 3}, 3),
          state: 'completed',
          file: '${root.path}/missing.mp4',
        ),
      );
      library = MediaLibrary(FileRepository(root.path, files, jobs), store);
      final relative = await library.packSeasonZip(drama, jobs);
      final zipFile = File('${root.path}/$relative');
      expect(await zipFile.exists(), isTrue);
      final archive = ZipDecoder().decodeBytes(await zipFile.readAsBytes());
      expect(archive.files.map((file) => file.name).toList(), [
        '\u7b2c001\u96c6.mp4',
        '\u7b2c002\u96c6.mp4',
      ]);
      expect(archive.files.first.content, List.filled(4096, 1));
      expect(archive.files.last.content, List.filled(4096, 2));
    } finally {
      await library?.close();
      library?.dispose();
      store.dispose();
      await root.delete(recursive: true);
    }
  });
}
