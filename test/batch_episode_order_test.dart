import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/batch_downloads.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'episode_order_test.dart' show entry;

void main() {
  test(
    'batch queue respects source sequence and keeps distinct same-number entries',
    () {
      final item = BatchDownloadItem(FixtureRepository.free);
      item.detail = DramaDetail(item.drama, [
        entry('normal', 1, order: 3, revision: 'r1'),
        entry('special', 900, order: 1, revision: 'r1'),
        entry('normal', 1, order: 3, revision: 'r1'),
        entry('alternate', 1, order: 2, revision: 'r1'),
      ]);
      expect(item.pending(true).map((e) => e.id), [
        'special',
        'alternate',
        'normal',
      ]);
    },
  );
  test('batch legacy fallback deterministically orders equal numbers', () {
    final item = BatchDownloadItem(FixtureRepository.free);
    item.detail = DramaDetail(item.drama, [
      entry('z', 1),
      entry('a', 1),
      entry('later', 2),
    ]);
    expect(item.episodes(false).map((e) => e.id), ['a', 'z', 'later']);
  });
}
