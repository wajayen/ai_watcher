import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_file_transfer_test.dart' show FileTransferRepository;
import 'lan_network_recovery_test.dart' show NetworkController;

DownloadJob seasonJob(int index, {String? chapter}) => DownloadJob(
  id: index.toString().padLeft(6, '0'),
  drama: FixtureRepository.free,
  episode: Episode({
    'id': chapter ?? 'chapter-$index',
    'title': '第 $index 集',
    'currentEpisode': index,
  }, index),
  state: 'completed',
  bytes: 36,
);
Map<String, dynamic> row(DownloadJob job) => {
  'id': job.id,
  'drama': job.drama.toJson(),
  'chapter': job.episode.raw,
  'index': job.episode.number,
  'state': 'completed',
  'bytes': 36,
};

class SeasonRepository extends FileTransferRepository {
  bool mismatch = false, changed = false, legacy = false;
  final requestsByVersion = <int>[];
  int rootRequests = 0;
  int preparing = 0, currentEpisode = 0;
  bool failThird = false, skipFirst = false;
  final committed = <int>[];
  @override
  Future<List<DownloadJob>> downloads() async =>
      skipFirst ? [seasonJob(1)] : [];
  @override
  Future<Map<String, dynamic>> downloadTransfer(
    String command, {
    String id = '',
    DownloadJob? job,
    Map<String, dynamic> transfer = const {},
  }) async {
    if (command == 'begin') currentEpisode = job!.episode.number;
    if (command == 'status' && failThird && currentEpisode == 3) {
      return {'state': 'failed', 'bytes': 0, 'total': 36};
    }
    return super.downloadTransfer(
      command,
      id: id,
      job: job,
      transfer: transfer,
    );
  }

  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'request') {
      if (data['path'] == 'media/catalog') {
        final body = data['payload'] as Map;
        final after = body['after'] as String;
        final version = body['catalogVersion'] as int? ?? 1;
        requestsByVersion.add(version);
        if ((body['dramaId'] as String? ?? '').isEmpty) rootRequests++;
        if (!legacy && (body['dramaId'] as String? ?? '').isEmpty) {
          return {
            'catalogVersion': 2,
            'snapshot': 'a' * 32,
            'items': [
              {
                'drama':
                    (after.isEmpty
                            ? const Drama(
                                id: 'hongguo:other',
                                source: 'hongguo',
                                title: 'Other',
                              )
                            : FixtureRepository.free)
                        .toJson(),
                'count': mismatch ? 66 : 65,
                'bytes': 2340,
              },
            ],
            'next': after.isEmpty ? 'root-next' : '',
          };
        }
        final start = after.isEmpty ? 1 : 61;
        return {
          if (!legacy) ...{
            'catalogVersion': version,
            if (version == 3) 'total': mismatch ? 66 : 65,
            'snapshot': changed && start == 61 ? 'b' * 32 : 'a' * 32,
          },
          'items': [
            for (var i = start; i <= (start == 1 ? 60 : 65); i++)
              row(seasonJob(i)),
          ],
          'next': start == 1 ? seasonJob(60).id : '',
        };
      }
      if (data['path'] == 'media/transfer/prepare') {
        preparing++;
        final result = await super.lan(command, data);
        return {
          ...result,
          'token': preparing.toRadixString(16).padLeft(32, 'a'),
        };
      }
      if (data['path'] == 'media/transfer/commit') {
        committed.add(currentEpisode);
      }
    }
    return super.lan(command, data);
  }
}

Future<NetworkController> controller(
  SeasonRepository repository, {
  int catalog = 2,
  int fileTransfer = 1,
}) async {
  SharedPreferences.setMockInitialValues({});
  final store = LocalStore.forTesting(await SharedPreferences.getInstance());
  await store.saveLanSettings({'enabled': true});
  final link = NetworkController(repository, store);
  await link.ensureEnabled();
  link.connection = LanConnection(
    peer: LanPeer(
      id: 'e' * 32,
      name: 'Synthetic peer',
      pin: 'f' * 64,
      kind: 'computer',
      port: 40001,
    ),
    address: '192.168.1.2:40001',
    token: 'c' * 32,
    account: 'synthetic',
    user: 'synthetic',
    sources: {'hongguo'},
    autoSync: false,
    mediaTransport: 2,
    fileTransfer: fileTransfer,
    mediaCatalog: catalog,
  );
  return link;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'season runner keeps duplicate episode numbers with distinct chapter IDs',
    () async {
      final first = seasonJob(1, chapter: 'first');
      final second = DownloadJob(
        id: 'second',
        drama: FixtureRepository.free,
        episode: Episode({
          'id': 'second',
          'title': '特別篇',
          'currentEpisode': 1,
        }, 1),
        state: 'completed',
      );
      final visited = <String>[];
      final result = await transferSeasonFiles(
        [first, second],
        local: [],
        move: false,
        current: () => true,
        onProgress: (_) {},
        receive: (job, progress) async {
          visited.add(job.episode.id);
          return const LanFileTransferReceipt('saved');
        },
      );
      expect(visited, ['first', 'second']);
      expect(result.count(LanSeasonEntryState.copied), 2);
    },
  );
  test(
    'season runner skips existing files and records failures and unconfirmed moves',
    () async {
      var active = 0, maximum = 0;
      final progress = <LanSeasonProgress>[];
      final result = await transferSeasonFiles(
        [for (var i = 1; i <= 65; i++) seasonJob(i)],
        local: [seasonJob(1)],
        move: true,
        current: () => true,
        onProgress: progress.add,
        receive: (job, onProgress) async {
          active++;
          if (active > maximum) maximum = active;
          try {
            await Future<void>.delayed(Duration.zero);
            onProgress(36, 36);
            if (job.episode.number == 3) throw StateError('synthetic failure');
            return LanFileTransferReceipt(
              'saved',
              sourceRemoved: job.episode.number != 4,
            );
          } finally {
            active--;
          }
        },
      );
      expect(maximum, 1);
      expect(result.count(LanSeasonEntryState.moved), 62);
      expect(result.count(LanSeasonEntryState.failed), 1);
      expect(result.count(LanSeasonEntryState.skipped), 1);
      expect(result.count(LanSeasonEntryState.retained), 1);
      expect(progress.last.processed, 65);
      expect(result.stopped, isFalse);
    },
  );
  test(
    'season cancellation leaves all remaining episodes unprocessed',
    () async {
      var current = true;
      final result = await transferSeasonFiles(
        [seasonJob(1), seasonJob(2), seasonJob(3)],
        local: [],
        move: true,
        current: () => current,
        onProgress: (_) {},
        receive: (job, progress) async {
          current = false;
          return const LanFileTransferReceipt('moved', sourceRemoved: true);
        },
      );
      expect(result.entries, hasLength(1));
      expect(result.total, 3);
      expect(result.stopped, isTrue);
    },
  );
  test(
    'duplicate identity is rejected before any file is transferred',
    () async {
      var called = false;
      await expectLater(
        transferSeasonFiles(
          [seasonJob(1), seasonJob(1)],
          local: [],
          move: false,
          current: () => true,
          onProgress: (_) {},
          receive: (job, progress) async {
            called = true;
            return const LanFileTransferReceipt('unexpected');
          },
        ),
        throwsFormatException,
      );
      expect(called, isFalse);
    },
  );
  for (final catalog in [1, 2, 3]) {
    test(
      'complete season reads all pages with catalog version $catalog',
      () async {
        final repository = SeasonRepository()..legacy = catalog == 1;
        final link = await controller(repository, catalog: catalog);
        try {
          final jobs = await link.readCompletedSeason(
            FixtureRepository.free,
            cancelled: () => false,
          );
          expect(jobs, hasLength(65));
          expect(jobs.last.episode.number, 65);
          expect(
            repository.requestsByVersion,
            List.filled(catalog == 2 ? 4 : 2, catalog),
          );
          expect(repository.rootRequests, catalog == 3 ? 0 : 2);
        } finally {
          await link.close();
          link.dispose();
        }
      },
    );
  }

  test(
    'direct season lookup rejects a list that does not match its count',
    () async {
      final repository = SeasonRepository()..mismatch = true;
      final link = await controller(repository, catalog: 3);
      try {
        await expectLater(
          link.receiveCompletedSeason(
            FixtureRepository.free,
            move: true,
            cancelled: () => false,
            onProgress: (_) {},
          ),
          throwsFormatException,
        );
        expect(repository.preparing, 0);
        expect(repository.rootRequests, 0);
      } finally {
        await link.close();
        link.dispose();
      }
    },
  );
  for (final mode in ['count', 'snapshot']) {
    test('invalid season $mode never starts a partial transfer', () async {
      final repository = SeasonRepository()
        ..mismatch = mode == 'count'
        ..changed = mode == 'snapshot';
      final link = await controller(repository);
      try {
        await expectLater(
          link.receiveCompletedSeason(
            FixtureRepository.free,
            move: true,
            cancelled: () => false,
            onProgress: (_) {},
          ),
          throwsFormatException,
        );
        expect(repository.preparing, 0);
        repository.mismatch = false;
        repository.changed = false;
        final result = await link.receiveCompletedSeason(
          FixtureRepository.free,
          move: false,
          cancelled: () => false,
          onProgress: (_) {},
        );
        expect(result.count(LanSeasonEntryState.copied), 65);
      } finally {
        await link.close();
        link.dispose();
      }
    });
  }
  test(
    'batch move fetches 65 episodes, skips local and never deletes a failed episode',
    () async {
      final repository = SeasonRepository()
        ..failThird = true
        ..skipFirst = true;
      final link = await controller(repository);
      try {
        final result = await link.receiveCompletedSeason(
          FixtureRepository.free,
          move: true,
          cancelled: () => false,
          onProgress: (_) {},
        );
        expect(result.total, 65);
        expect(result.count(LanSeasonEntryState.moved), 63);
        expect(result.count(LanSeasonEntryState.skipped), 1);
        expect(result.count(LanSeasonEntryState.failed), 1);
        expect(repository.committed, isNot(contains(1)));
        expect(repository.committed, isNot(contains(3)));
        expect(repository.committed, contains(65));
      } finally {
        await link.close();
        link.dispose();
      }
    },
  );
}
