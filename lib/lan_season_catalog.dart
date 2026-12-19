part of 'lan_controller.dart';

extension LanSeasonCatalog on LanController {
  Future<List<DownloadJob>> readCompletedSeason(
    Drama drama, {
    required bool Function() cancelled,
    Set<String>? requestGroup,
  }) async {
    final remote = connection;
    final epoch = store.profileEpoch;
    void check() {
      if (remote == null ||
          !receiving ||
          connection != remote ||
          store.profileEpoch != epoch ||
          !store.canDownload ||
          !store.allowsSource(drama.source) ||
          cancelled()) {
        throw StateError('整季清單讀取已取消或連線已變更');
      }
    }

    check();
    final jobs = <String, DownloadJob>{};
    var cursor = '';
    var snapshot = '';
    int? expected;
    var scannedTitles = 0;
    if (remote!.mediaCatalog >= 2) {
      final direct = remote.mediaCatalog >= 3;
      Map<String, dynamic>? initialPage;
      if (direct) {
        initialPage = await readIndexedDownloads(
          requestGroup: requestGroup,
          dramaId: drama.id,
          direct: true,
        );
        check();
        snapshot = lanText(initialPage['snapshot'], 32);
        final total = initialPage['total'];
        if (total is! int || total < 0 || total > 100000) {
          throw const FormatException('整季集數無效');
        }
        expected = total;
      } else {
        do {
          final page = await readIndexedDownloads(
            requestGroup: requestGroup,
            snapshot: snapshot,
            after: cursor,
          );
          check();
          final value = lanText(page['snapshot'], 32);
          if (snapshot.isNotEmpty && snapshot != value) {
            throw const FormatException('整季清單快照已變更');
          }
          snapshot = value;
          scannedTitles += (page['items'] as List).length;
          if (scannedTitles > 100000) throw const FormatException('整季劇目清單過大');
          for (final row in page['items'] as List) {
            final value = lanMap(row);
            if (lanDrama(value['drama']).id == drama.id) {
              expected = intValue(value['count']);
              if (expected < 1 || expected > 100000) {
                throw const FormatException('整季集數無效');
              }
            }
          }
          final next = lanText(page['next'], 512, empty: true);
          if (next.isNotEmpty &&
              (next.compareTo(cursor) <= 0 ||
                  (page['items'] as List).isEmpty)) {
            throw const FormatException('整季劇目分頁無效');
          }
          cursor = next;
          if (cursor.isNotEmpty) {
            await Future<void>.delayed(const Duration(milliseconds: 100));
          }
        } while (expected == null && cursor.isNotEmpty);
      }
      if (expected == null) return [];
      cursor = '';
      do {
        check();
        final page =
            initialPage ??
            await readIndexedDownloads(
              requestGroup: requestGroup,
              snapshot: snapshot,
              after: cursor,
              dramaId: drama.id,
              direct: direct,
            );
        initialPage = null;
        check();
        if (page['snapshot'] != snapshot) {
          throw const FormatException('整季清單快照已變更');
        }
        if (direct && page['total'] != expected) {
          throw const FormatException('整季集數與清單不符');
        }
        final before = jobs.length;
        for (final row in page['items'] as List) {
          final value = lanMap(row);
          final actual = lanDrama(value['drama']);
          final job = DownloadJob.fromJson({
            ...value,
            'drama': actual.toJson(),
          });
          lanText(job.id, 512);
          if (actual.id != drama.id ||
              actual.source != drama.source ||
              !job.completed ||
              job.episode.number < 1) {
            throw const FormatException('整季分集資料無效');
          }
          jobs[job.id] = job;
        }
        final next = lanText(page['next'], 512, empty: true);
        if (next.isNotEmpty &&
            (next.compareTo(cursor) <= 0 ||
                before == jobs.length ||
                jobs.length >= expected)) {
          throw const FormatException('整季分集分頁無效');
        }
        cursor = next;
        if (cursor.isNotEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        if (jobs.length > expected) throw const FormatException('整季集數與清單不符');
      } while (cursor.isNotEmpty);
      if (jobs.length != expected) throw const FormatException('整季集數不完整，請重新整理');
    } else {
      var scanned = 0;
      do {
        check();
        final page = await completedDownloads(
          after: cursor,
          requestGroup: requestGroup,
        );
        check();
        for (final job in page.items) {
          if (job.drama.id == drama.id) jobs[job.id] = job;
        }
        scanned += page.items.length;
        if (scanned > 100000 ||
            page.next.isNotEmpty &&
                (page.next.compareTo(cursor) <= 0 || page.items.isEmpty)) {
          throw const FormatException('整季分頁無效或清單過大');
        }
        cursor = page.next;
        if (cursor.isNotEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } while (cursor.isNotEmpty);
    }
    final rows = jobs.values.toList();
    sortEpisodeItems(rows, (job) => job.episode);
    return rows;
  }
}
