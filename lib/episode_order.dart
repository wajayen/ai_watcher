import 'models.dart';

void sortEpisodeItems<T>(List<T> items, Episode Function(T) episode) {
  final revisions = items.map((item) => episode(item).sequenceRevision).toSet();
  final useSequence =
      revisions.length == 1 &&
      !revisions.contains('') &&
      items.every((item) => episode(item).sequenceOrder > 0);
  items.sort((left, right) {
    final a = episode(left), b = episode(right);
    final order = useSequence
        ? a.sequenceOrder.compareTo(b.sequenceOrder)
        : a.number.compareTo(b.number);
    return order != 0 ? order : a.identity.compareTo(b.identity);
  });
}

List<Episode> uniqueDownloadEpisodes(Iterable<Episode> episodes) {
  final unique = <String, Episode>{};
  for (final episode in episodes) {
    unique.putIfAbsent(episode.identity, () => episode);
  }
  final rows = unique.values.toList();
  sortEpisodeItems(rows, (episode) => episode);
  return rows;
}
