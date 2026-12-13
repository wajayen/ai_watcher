import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/models.dart';
import 'package:watcher/lan_controller.dart';
import 'fixtures.dart';
import 'lan_download_match_test.dart' show MatchRepository;
import 'lan_season_transfer_test.dart' show controller;

class LateLookupRepository extends MatchRepository {
  LateLookupRepository() : super('http://127.0.0.1:1/1.mp4', false);
  final entered = Completer<void>();
  final reply = Completer<void>();
  final released = Completer<void>();
  int lookupRequests = 0;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'request' && data['path'] == 'status') {
      return {'account': 'synthetic', 'manual': true};
    }
    if (command == 'request' && data['path'] == 'media/prepare') {
      lookupRequests++;
      if (!entered.isCompleted) entered.complete();
      await reply.future;
    }
    final result = await super.lan(command, data);
    if (command == 'request' &&
        data['path'] == 'media/release' &&
        !released.isCompleted) {
      released.complete();
    }
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final cancel in [false, true]) {
    test(
      'LAN lookup ${cancel ? 'cancel' : 'deadline'} returns before late prepare and releases it',
      () async {
        final repository = LateLookupRepository();
        final link = await controller(repository);
        final episode = Episode({'id': 'chapter-1', 'currentEpisode': 1}, 1);
        try {
          final watch = Stopwatch()..start();
          final work = link.downloadedPlayback(FixtureRepository.free, episode);
          await repository.entered.future;
          if (cancel) link.cancelDownloadedPlaybackLookups();
          expect(await work.timeout(const Duration(seconds: 8)), isNull);
          expect(watch.elapsedMilliseconds, lessThan(cancel ? 1000 : 7500));
          if (!cancel) {
            expect(
              await link.downloadedPlayback(FixtureRepository.free, episode),
              isNull,
            );
            expect(repository.lookupRequests, 1);
          }
          repository.reply.complete();
          await repository.released.future.timeout(const Duration(seconds: 1));
          expect(repository.trace, contains('mediaClose:'));
          expect(repository.trace, isNot(contains('mediaOpen:')));
        } finally {
          if (!repository.reply.isCompleted) repository.reply.complete();
          await link.close();
          link.dispose();
        }
      },
    );
  }
}
