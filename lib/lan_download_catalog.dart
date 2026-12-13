part of 'lan_controller.dart';

class _LanCatalogSnapshot {
  _LanCatalogSnapshot(this.remote, this.groups)
    : id = lanID(),
      ids = groups.keys.toList()..sort();
  final LanConnection remote;
  final Map<String, List<DownloadJob>> groups;
  final String id;
  final List<String> ids;
  DateTime used = DateTime.now();
}

extension LanDownloadCatalog on LanController {
  Future<Map<String, dynamic>> _indexedDownloadCatalog(
    Map<String, dynamic> body,
    LanConnection remote,
  ) async {
    final snapshotID = lanText(body['snapshot'] ?? '', 32, empty: true);
    final after = lanText(body['after'] ?? '', 512, empty: true);
    final dramaID = lanText(body['dramaId'] ?? '', 512, empty: true);
    var snapshot = _catalogSnapshot;
    if (snapshotID.isEmpty) {
      if (after.isNotEmpty || dramaID.isNotEmpty) throw StateError('請先讀取劇目索引');
      final jobs = await repository.downloads();
      if (!receiving || connection != remote) throw StateError('裝置連線已變更');
      final groups = <String, List<DownloadJob>>{};
      for (final job in jobs) {
        if (job.completed &&
            store.allowsSource(job.drama.source) &&
            remote.sources.contains(job.drama.source)) {
          (groups[job.drama.id] ??= []).add(job);
        }
      }
      for (final rows in groups.values) {
        rows.sort((a, b) => a.id.compareTo(b.id));
      }
      snapshot = _LanCatalogSnapshot(remote, groups);
      _catalogSnapshot = snapshot;
    }
    if (snapshot == null ||
        snapshot.remote != remote ||
        snapshotID.isNotEmpty && snapshotID != snapshot.id ||
        DateTime.now().difference(snapshot.used) > const Duration(minutes: 5)) {
      throw StateError('區網目錄已更新或過期，請重新整理');
    }
    snapshot.used = DateTime.now();
    final items = <Map<String, dynamic>>[];
    String next = '';
    if (dramaID.isEmpty) {
      final ids = snapshot.ids
          .where((id) => id.compareTo(after) > 0)
          .take(61)
          .toList();
      for (final id in ids.take(60)) {
        final jobs = snapshot.groups[id]!;
        items.add({
          'drama': lanCompactDrama(jobs.first.drama).toJson(),
          'count': jobs.length,
          'bytes': jobs.fold<int>(0, (sum, job) => sum + job.bytes),
        });
      }
      if (ids.length > 60) next = ids[59];
    } else {
      final rows = (snapshot.groups[dramaID] ?? <DownloadJob>[])
          .where((job) => job.id.compareTo(after) > 0)
          .take(61)
          .toList();
      for (final job in rows.take(60)) {
        items.add({
          'id': job.id,
          'drama': lanCompactDrama(job.drama).toJson(),
          'chapter': {
            'id': job.episode.id,
            'title': job.episode.title,
            'currentEpisode': job.episode.number,
            'sequenceOrder': job.episode.sequenceOrder,
            'sequenceCount': job.episode.sequenceCount,
            'sequenceRevision': job.episode.sequenceRevision,
          },
          'index': job.episode.number,
          'state': 'completed',
          'bytes': job.bytes,
          'actualQuality': job.actualQuality,
          'created': job.created,
        });
      }
      if (rows.length > 60) next = rows[59].id;
    }
    return {
      'catalogVersion': 2,
      'snapshot': snapshot.id,
      'items': items,
      'next': next,
    };
  }

  Future<Map<String, dynamic>> readIndexedDownloads({
    String snapshot = '',
    String after = '',
    String dramaId = '',
    Set<String>? requestGroup,
  }) async {
    final remote = connection;
    if (remote == null ||
        !receiving ||
        !store.canDownload ||
        remote.mediaCatalog < 2) {
      throw StateError('裝置尚未連線或不支援劇目索引');
    }
    final data = await _request(
      'media/catalog',
      {
        'catalogVersion': 2,
        'snapshot': snapshot,
        'after': after,
        'dramaId': dramaId,
      },
      timeoutMs: 8000,
      requestGroup: requestGroup,
    );
    if (connection != remote || !receiving) throw StateError('裝置連線已變更');
    final rows = data['items'];
    if (data['catalogVersion'] != 2 || rows is! List || rows.length > 60) {
      throw const FormatException('區網索引無效');
    }
    lanText(data['snapshot'], 32);
    lanText(data['next'], 512, empty: true);
    return data;
  }
}
