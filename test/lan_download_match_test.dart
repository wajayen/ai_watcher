import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_season_transfer_test.dart'
    show SeasonRepository, controller, seasonJob;

class _LocalHttpOverrides extends HttpOverrides {}

class MatchRepository extends SeasonRepository {
  MatchRepository(this.url, this.ambiguous);
  final String url;
  final bool ambiguous;
  final trace = <String>[];
  bool malformed = false;
  int prepares = 0;
  String? requestedID;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    trace.add('$command:${data['path'] ?? ''}');
    if (command == 'mediaOpen') return {'url': url};
    if (command == 'request' && data['path'] == 'media/prepare') {
      prepares++;
      requestedID =
          (((data['payload'] as Map)['intent'] as Map)['episodeId'] as String);
      return {
        'found': true,
        'secure': true,
        'token': 'a' * 32,
        'file': '1.mp4',
        'port': 40001,
        'mimeType': 'video/mp4',
        if (!malformed) 'decryptionKey': '',
        'quality': 1080,
      };
    }
    final result = await super.lan(command, data);
    if (ambiguous &&
        command == 'request' &&
        data['path'] == 'media/catalog' &&
        ((data['payload'] as Map)['dramaId'] as String? ?? '').isNotEmpty) {
      return {
        ...result,
        'items': [
          for (final row in result['items'] as List)
            if ((row as Map)['id'] == seasonJob(2).id)
              {
                ...row,
                'index': 1,
                'chapter': {...(row['chapter'] as Map), 'currentEpisode': 1},
              }
            else
              row,
        ],
      };
    }
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final intent = LanPlaybackIntent(
    drama: FixtureRepository.free,
    episodeID: 'chapter-2',
    episode: 1,
    position: 0,
  );
  test('matching uses chapter ID even when episode numbers repeat', () {
    final second = DownloadJob(
      id: 'second',
      drama: FixtureRepository.free,
      episode: Episode({
        'id': 'chapter-2',
        'title': 'special',
        'currentEpisode': 1,
      }, 1),
      state: 'completed',
    );
    expect(intent.completedDownload([seasonJob(1), second]), same(second));
    expect(
      LanPlaybackIntent(
        drama: FixtureRepository.free,
        episodeID: 'unknown',
        episode: 1,
        position: 0,
      ).completedDownload([seasonJob(1), second]),
      isNull,
    );
  });
  test('number-only identity refuses multiple completed matches', () {
    final request = LanPlaybackIntent(
      drama: FixtureRepository.free,
      episodeID: '',
      episode: 1,
      position: 0,
    );
    final first = seasonJob(1);
    final duplicate = DownloadJob(
      id: 'other',
      drama: FixtureRepository.free,
      episode: Episode({'id': 'other', 'currentEpisode': 1}, 1),
      state: 'completed',
    );
    expect(request.completedDownload([first]), same(first));
    expect(request.completedDownload([first, duplicate]), isNull);
  });
  test('same title from a different drama is never selected', () {
    final wrong = DownloadJob(
      id: 'wrong',
      drama: const Drama(id: 'hongguo:other', source: 'hongguo', title: '測試短劇'),
      episode: Episode({'id': 'chapter-2', 'currentEpisode': 1}, 1),
      state: 'completed',
    );
    expect(intent.completedDownload([wrong]), isNull);
  });
  for (final ambiguous in [false, true]) {
    test(
      'number-only LAN lookup validates remote candidates ambiguous=$ambiguous',
      () async {
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        server.listen((request) {
          request.response.statusCode = 200;
          request.response.contentLength = 36;
          request.response.close();
        });
        final repository = MatchRepository(
          'http://127.0.0.1:${server.port}/1.mp4',
          ambiguous,
        );
        final link = await controller(repository);
        try {
          final plan = await HttpOverrides.runWithHttpOverrides(
            () => link.downloadedPlayback(
              FixtureRepository.free,
              Episode({'title': 'number only', 'currentEpisode': 1}, 1),
            ),
            _LocalHttpOverrides(),
          );
          if (ambiguous) {
            expect(plan, isNull);
            expect(repository.prepares, 0);
          } else {
            expect(
              plan?.origin,
              PlaybackOrigin.lan,
              reason:
                  'prepares=${repository.prepares} ID=${repository.requestedID} trace=${repository.trace}',
            );
            expect(repository.requestedID, 'chapter-1');
            await link.releaseDownloadedPlayback(plan!.session);
          }
        } finally {
          await link.close();
          link.dispose();
          await server.close(force: true);
        }
      },
    );
  }
  test(
    'malformed remote metadata closes both gateway and source lease',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.statusCode = 200;
        request.response.contentLength = 36;
        request.response.close();
      });
      final repository = MatchRepository(
        'http://127.0.0.1:${server.port}/1.mp4',
        false,
      )..malformed = true;
      final link = await controller(repository);
      try {
        final plan = await HttpOverrides.runWithHttpOverrides(
          () => link.downloadedPlayback(
            FixtureRepository.free,
            Episode({'id': 'chapter-1', 'currentEpisode': 1}, 1),
          ),
          _LocalHttpOverrides(),
        );
        expect(plan, isNull);
        expect(repository.trace, contains('mediaClose:'));
        expect(repository.trace, contains('request:media/release'));
      } finally {
        await link.close();
        link.dispose();
        await server.close(force: true);
      }
    },
  );
}
