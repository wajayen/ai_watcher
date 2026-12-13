import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_download_match_test.dart' show MatchRepository;
import 'lan_season_transfer_test.dart' show controller;

class CancellableLookupRepository extends MatchRepository {
  CancellableLookupRepository(this.isCatalog)
    : super('http://127.0.0.1:1/media', false);
  final bool isCatalog;
  final entered = Completer<void>(), aborted = Completer<void>();
  String? activeID;
  final cancellations = <String>[];
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'request' &&
        data['path'] == (isCatalog ? 'media/catalog' : 'media/prepare')) {
      activeID = data['requestId'] as String;
      if (!entered.isCompleted) entered.complete();
      await aborted.future;
      throw StateError('underlying request cancelled');
    }
    if (command == 'cancel') {
      cancellations.add(data['requestId'] as String);
      if (data['requestId'] == activeID && !aborted.isCompleted) {
        aborted.complete();
      }
      return {};
    }
    return super.lan(command, data);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final catalog in [false, true]) {
    test(
      'lookup cancellation aborts the actual ${catalog ? 'catalog' : 'prepare'} request',
      () async {
        final repository = CancellableLookupRepository(catalog);
        final link = await controller(repository);
        try {
          final work = link.downloadedPlayback(
            FixtureRepository.free,
            Episode({'id': catalog ? '' : 'chapter-1'}, 1),
          );
          await repository.entered.future;
          link.cancelDownloadedPlaybackLookups();
          expect(await work, isNull);
          await repository.aborted.future.timeout(const Duration(seconds: 1));
          expect(repository.cancellations, [repository.activeID]);
          link.cancelDownloadedPlaybackLookups();
          expect(repository.cancellations, hasLength(1));
        } finally {
          await link.close();
          link.dispose();
        }
      },
    );
  }
}
