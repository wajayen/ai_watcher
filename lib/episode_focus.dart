import 'models.dart';

List<String> episodeFocusKeys(List<Episode> episodes) {
  final counts = <int, int>{};
  for (final episode in episodes) {
    counts.update(episode.number, (value) => value + 1, ifAbsent: () => 1);
  }
  return [
    for (var i = 0; i < episodes.length; i++)
      counts[episodes[i].number] == 1
          ? '${episodes[i].number}'
          : '${episodes[i].number}:$i',
  ];
}
