import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_season_journal.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/lan_season_transfer.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';

void main() {
  test(
    'season queue survives journal recreation and clears after completion',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final store = LocalStore.forTesting(prefs);
      addTearDown(store.dispose);
      final job = DownloadJob(
        id: 'pending',
        drama: FixtureRepository.free,
        episode: Episode({'id': 'special', 'currentEpisode': 1}, 1),
        state: 'completed',
      );
      await LanSeasonJournal(store, 'test').save([job]);
      final restored = await LanSeasonJournal(store, 'test').restore(job.drama);
      expect(restored.single.episode.id, 'special');
      expect(
        await LanSeasonJournal(store, 'other-profile').restore(job.drama),
        isEmpty,
      );
      await LanSeasonJournal(store, 'test').clear();
      expect(await LanSeasonJournal(store, 'test').restore(job.drama), isEmpty);
    },
  );
  test(
    'season resumes LAN partials and checkpoints each completed episode',
    () async {
      final remote = DownloadJob(
        id: 'remote',
        drama: FixtureRepository.free,
        episode: Episode({'id': 'a'}, 1),
        state: 'completed',
      );
      final partial = DownloadJob(
        id: 'local',
        drama: remote.drama,
        episode: remote.episode,
        state: 'paused',
        lanPending: true,
      );
      var received = 0, saved = 0;
      final result = await transferSeasonFiles(
        [remote],
        local: [partial],
        move: false,
        current: () => true,
        onProgress: (_) {},
        receive: (_, _) async {
          received++;
          return const LanFileTransferReceipt('ok');
        },
        checkpoint: (_) async {
          saved++;
        },
      );
      expect(received, 1);
      expect(saved, 1);
      expect(result.count(LanSeasonEntryState.copied), 1);
    },
  );
}
