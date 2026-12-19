part of 'lan_controller.dart';

class _LanCatalogSnapshot {
  _LanCatalogSnapshot(this.remote, this.groups, {this.dramaId = ''})
    : id = lanID(),
      ids = groups.keys.toList()..sort();
  final LanConnection remote;
  final Map<String, List<DownloadJob>> groups;
  final String id, dramaId;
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
    final direct = body['catalogVersion'] == 3;
    if (direct && dramaID.isEmpty) throw const FormatException('缺少整季查詢的劇目識別');
    var snapshot = direct ? _seasonCatalogSnapshot : _catalogSnapshot;
    if (snapshotID.isEmpty) {
      if (after.isNotEmpty || !direct && dramaID.isNotEmpty) {
        throw StateError('請先讀取劇目索引');
      }
      final epoch = store.profileEpoch;
      final jobs = await repository.downloads();
      if (!receiving || connection != remote || store.profileEpoch != epoch) {
        throw StateError('裝置連線已變更');
      }
      final groups = <String, List<DownloadJob>>{};
      for (final job in jobs) {
        if (job.completed &&
            (!direct || job.drama.id == dramaID) &&
            store.allowsSource(job.drama.source) &&
            remote.sources.contains(job.drama.source)) {
          (groups[job.drama.id] ??= []).add(job);
        }
      }
      for (final rows in groups.values) {
        rows.sort((a, b) => a.id.compareTo(b.id));
      }
      snapshot = _LanCatalogSnapshot(
        remote,
        groups,
        dramaId: direct ? dramaID : '',
      );
      if (direct) {
        _seasonCatalogSnapshot = snapshot;
      } else {
        _catalogSnapshot = snapshot;
      }
    }
    if (snapshot == null ||
        snapshot.remote != remote ||
        direct && snapshot.dramaId != dramaID ||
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
      'catalogVersion': direct ? 3 : 2,
      if (direct) 'total': snapshot.groups[dramaID]?.length ?? 0,
      'snapshot': snapshot.id,
      'items': items,
      'next': next,
    };
  }

  Future<Map<String, dynamic>> readIndexedDownloads({
    String snapshot = '',
    String after = '',
    String dramaId = '',
    bool direct = false,
    Set<String>? requestGroup,
  }) async {
    final remote = connection;
    final version = direct ? 3 : 2;
    if (remote == null ||
        !receiving ||
        !store.canDownload ||
        remote.mediaCatalog < version) {
      throw StateError('裝置尚未連線或不支援劇目索引');
    }
    final data = await _request(
      'media/catalog',
      {
        'catalogVersion': version,
        'snapshot': snapshot,
        'after': after,
        'dramaId': dramaId,
      },
      timeoutMs: 8000,
      requestGroup: requestGroup,
    );
    if (connection != remote || !receiving) throw StateError('裝置連線已變更');
    final rows = data['items'];
    if (data['catalogVersion'] != version ||
        rows is! List ||
        rows.length > 60) {
      throw const FormatException('區網索引無效');
    }
    lanText(data['snapshot'], 32);
    lanText(data['next'], 512, empty: true);
    return data;
  }
}
