import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/media_library.dart';
import 'package:watcher/media_pipeline.dart';

import 'fixtures.dart';

class _Repository extends FixtureRepository {
  _Repository(this.directory);
  final String directory;
  int leases = 0;
  @override
  Future<String> downloadDirectory() async => directory;
  @override
  Future<int> workLease(String id, String command) async =>
      command == 'start' ? ++leases : --leases;
}

class _Executor implements MediaExecutor {
  @override
  Future<MediaProbe> probe(String file, {String decryptionKey = ''}) async =>
      throw UnimplementedError();
  @override
  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  }) async => throw UnimplementedError();
  @override
  Future<void> cancel() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final committed in [false, true]) {
    test(
      'media recovery preserves the ${committed ? 'committed' : 'previous'} generation',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'watcher-commit-fixture-',
        );
        SharedPreferences.setMockInitialValues({});
        final store = LocalStore.forTesting(
          await SharedPreferences.getInstance(),
        );
        final repository = _Repository(directory.path);
        final library = MediaLibrary(repository, store, executor: _Executor());
        final index = jsonEncode({
          'items': [],
          'skipped': [],
          'showFolders': {},
          'specialNumbers': {},
        });
        final target = File(
          path.join(directory.path, 'library', 'synthetic', 'full.mkv'),
        );
        final transaction = await Directory(
          path.join(directory.path, '.media-commit-fixture'),
        ).create();
        try {
          await target.parent.create(recursive: true);
          await target.writeAsString('new-synthetic-bytes');
          await File(
            path.join(directory.path, 'media-library.json'),
          ).writeAsString(committed ? index : 'incomplete-index');
          await File(
            path.join(transaction.path, 'old-0'),
          ).writeAsString('previous-synthetic-bytes');
          await File(path.join(transaction.path, 'old-1')).writeAsString(index);
          await File(path.join(transaction.path, 'journal.json')).writeAsString(
            jsonEncode({
              'schema': 1,
              'entries': [
                {
                  'target': path.relative(target.path, from: directory.path),
                  'existed': true,
                },
                {'target': 'media-library.json', 'existed': true},
              ],
            }),
          );
          if (committed) {
            await File(
              path.join(transaction.path, 'committed'),
            ).writeAsString('1');
          }
          await library.reload();
          expect(
            await target.readAsString(),
            committed ? 'new-synthetic-bytes' : 'previous-synthetic-bytes',
          );
          expect(await transaction.exists(), isFalse);
          expect(repository.leases, 0);
        } finally {
          await library.close();
          library.dispose();
          store.dispose();
          await store.closed;
          await directory.delete(recursive: true);
        }
      },
    );
  }
}
