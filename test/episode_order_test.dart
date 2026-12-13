import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/episode_order.dart';
import 'package:watcher/models.dart';

Episode entry(String id, int number, {int order = 0, String revision = ''}) =>
    Episode({
      'id': id,
      'currentEpisode': number,
      'sequenceOrder': order,
      'sequenceRevision': revision,
    }, number);

void main() {
  test('same number with different IDs keeps both episodes', () {
    final rows = uniqueDownloadEpisodes([
      entry('a', 1),
      entry('b', 1),
      entry('a', 1),
    ]);
    expect(rows.map((e) => e.id), ['a', 'b']);
  });
  test('matching sequence revision preserves specials and source order', () {
    final rows = uniqueDownloadEpisodes([
      entry('special', 900, order: 1, revision: 'v1'),
      entry('normal', 1, order: 2, revision: 'v1'),
    ]);
    expect(rows.map((e) => e.id), ['special', 'normal']);
  });
  test('legacy episodes without IDs deduplicate by number', () {
    expect(
      uniqueDownloadEpisodes([
        entry('', 2),
        entry('', 1),
        entry('', 2),
      ]).map((e) => e.number),
      [1, 2],
    );
  });
  test('different sequence revisions use numeric fallback', () {
    expect(
      uniqueDownloadEpisodes([
        entry('a', 2, order: 1, revision: 'old'),
        entry('b', 1, order: 2, revision: 'new'),
      ]).map((e) => e.id),
      ['b', 'a'],
    );
  });
}
