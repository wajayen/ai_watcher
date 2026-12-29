part of 'lan_controller.dart';

Iterable<List<LanRecord>> _lanRecordBatches(Iterable<LanRecord> records) sync* {
  var batch = <LanRecord>[];
  var bytes = 0;
  for (final record in records) {
    final size = utf8.encode(jsonEncode(record.toJson())).length + 1;
    if (size > 512 * 1024) throw StateError('單筆同步記錄過大，請先處理記錄衝突');
    if (batch.isNotEmpty && (batch.length == 16 || bytes + size > 640 * 1024)) {
      yield batch;
      batch = [];
      bytes = 0;
    }
    batch.add(record);
    bytes += size;
  }
  if (batch.isNotEmpty) yield batch;
}

class _LanIncomingSync {
  _LanIncomingSync({
    required this.operation,
    required this.base,
    required this.finalHash,
    required this.sources,
    required this.remote,
    required this.count,
    required this.automatic,
  });
  final String operation, base, finalHash;
  final Set<String> sources;
  final LanConnection remote;
  final int count;
  final bool automatic;
  final Map<String, LanRecord> records = {};
  DateTime updated = DateTime.now();
  int bytes = 0;
  bool committing = false;
}

extension LanSynchronization on LanController {
  Set<String> _scope(LanConnection remote) => remote.sources.intersection(
    store.sources.map((source) => source.id).toSet(),
  );

  void _checkSync(int ticket, LanConnection remote) {
    if (_disposed ||
        ticket != _syncTicket ||
        connection != remote ||
        store.locked ||
        store.profileEpoch != _sessionEpoch) {
      throw StateError('同步已取消，已儲存的記錄會保留');
    }
  }

  Future<void> beginManual() async {
    _manual = true;
    await cancelSync();
    _manual = true;
    _notify();
  }

  void endManual() {
    _manual = false;
    _notify();
    flush();
  }

  Future<void> cancelSync() async {
    _syncTicket++;
    if (_syncing) syncMessage = '正在取消，已儲存的記錄會保留';
    _notify();
    await _requests.cancel(owner: 'sync');
    if (_incomingSync != null) {
      final committing = _incomingSync!.committing;
      _incomingSync = null;
      syncMessage = committing
          ? '已取消後續同步，正在儲存的記錄可能已寫入；再次合併可確認'
          : '已取消接收，未提交的記錄已捨棄';
    }
    await _syncWork;
    _notify();
  }

  Future<T> _syncOperation<T>(Future<T> Function(int ticket) operation) async {
    if (_syncing || _incomingSync != null) throw StateError('正在同步，請稍候');
    _syncing = true;
    final ticket = ++_syncTicket;
    final run = _run;
    final epoch = store.profileEpoch;
    final completed = Completer<void>();
    _syncWork = completed.future;
    _notify();
    try {
      return await operation(ticket);
    } catch (failure) {
      if (run == _run && epoch == store.profileEpoch) {
        syncMessage = failure is FormatException
            ? '同步資料格式異常：${failure.message}'
            : failure.toString();
      }
      rethrow;
    } finally {
      _syncing = false;
      _syncWork = null;
      completed.complete();
      _notify();
    }
  }

  Future<LanPreview> preview(LanSyncMode mode) =>
      _syncOperation((ticket) => _planSync(mode, ticket));

  Future<void> synchronize({bool automatic = false}) async {
    if (automatic &&
        (_manual || !autoSync || connection?.autoSync != true || syncing)) {
      return;
    }
    await _syncOperation((ticket) async {
      final preview = await _planSync(LanSyncMode.merge, ticket);
      await _commitSync(preview, ticket, automatic: automatic);
    });
  }

  Future<void> applyPreview(LanPreview preview) => _syncOperation(
    (ticket) => _commitSync(preview, ticket, automatic: false),
  );

  Future<LanPreview> _planSync(LanSyncMode mode, int ticket) async {
    final remote = connection;
    if (remote == null) throw StateError('請先連線裝置');
    final sources = _scope(remote);
    if (sources.isEmpty) throw StateError('兩端目前使用者沒有共同可用的站源');
    _checkSync(ticket, remote);
    final localDocument = store.lanDocument;
    final localBase = localDocument.hashFor(sources);
    final localRecords = {
      for (final entry in localDocument.records.entries)
        if (sources.contains(entry.value.drama.source)) entry.key: entry.value,
    };
    final hashes = <String, String>{};
    var offset = 0;
    var remoteBase = '';
    var remoteSkipped = 0;
    syncMessage = '正在比對雙方記錄';
    _notify();
    var summaryPages = 0;
    final syncDeadline = DateTime.now().add(const Duration(minutes: 12));
    while (true) {
      _checkSync(ticket, remote);
      summaryPages++;
      if (summaryPages > 40 || DateTime.now().isAfter(syncDeadline)) {
        throw StateError('記錄比對已中止（超過 12 分鐘或 40 頁），請稍後重新同步');
      }
      syncMessage = '正在比對雙方記錄（第 $summaryPages 頁）';
      _notify();
      final summary = await _request('sync/summary', {
        'sources': sources.toList(),
        'offset': offset,
        if (remoteBase.isNotEmpty) 'base': remoteBase,
      }, owner: 'sync');
      _checkSync(ticket, remote);
      final base = lanText(summary['base'], 64);
      if (remoteBase.isNotEmpty && remoteBase != base) {
        if (summaryPages >= 12) {
          throw StateError('對方記錄在比對期間持續更新，請稍後重新同步');
        }
        syncMessage = '對方記錄已更新，重新比對';
        _notify();
        offset = 0;
        remoteBase = '';
        remoteSkipped = 0;
        hashes.clear();
        summaryPages = 0;
        continue;
      }
      remoteBase = base;
      final items = lanMap(summary['items']);
      if (items.length > 128 ||
          hashes.length + items.length > LanDocument.limit) {
        throw const FormatException('對方記錄超過同步上限');
      }
      for (final entry in items.entries) {
        if (hashes.containsKey(entry.key)) {
          throw const FormatException('對方版本摘要重複');
        }
        hashes[lanText(entry.key, 512)] = lanText(entry.value, 64);
      }
      remoteSkipped = intValue(summary['skipped']).clamp(0, LanDocument.limit);
      final next = summary['next'];
      if (next == null) break;
      if (next is! int || next != offset + items.length || next <= offset) {
        throw const FormatException('對方分頁摘要無效');
      }
      offset = next;
    }
    final remoteRecords = <String, LanRecord>{};
    final fetch = <String>[];
    for (final entry in hashes.entries) {
      final local = localRecords[entry.key];
      if (local?.hash == entry.value) {
        remoteRecords[entry.key] = local!;
      } else {
        fetch.add(entry.key);
      }
    }
    for (var start = 0; start < fetch.length;) {
      _checkSync(ticket, remote);
      final keys = fetch.sublist(start, min(start + 16, fetch.length));
      final response = await _request('sync/records', {
        'base': remoteBase,
        'sources': sources.toList(),
        'ids': keys,
      }, owner: 'sync');
      _checkSync(ticket, remote);
      final rows = response['records'];
      if (rows is! List || rows.isEmpty || rows.length > keys.length) {
        throw const FormatException('對方差異記錄不完整');
      }
      final returnedKeys = keys.take(rows.length).toSet();
      for (final row in rows) {
        final record = LanRecord.fromJson(row);
        if (!returnedKeys.contains(record.id) ||
            record.hash != hashes[record.id] ||
            remoteRecords.containsKey(record.id) ||
            !sources.contains(record.drama.source)) {
          throw const FormatException('對方記錄與版本摘要不一致');
        }
        remoteRecords[record.id] = record;
      }
      start += rows.length;
    }
    final result = <String, LanRecord>{};
    final writer = localDocument.copy();
    for (final id in {...localRecords.keys, ...remoteRecords.keys}) {
      final a = localRecords[id], b = remoteRecords[id];
      var record = a == null
          ? b!
          : b == null
          ? a
          : a.merge(b);
      if (mode != LanSyncMode.merge) {
        final authority = mode == LanSyncMode.push ? a : b;
        final followed = authority?.followed == true;
        record = LanRecord(
          drama: authority?.drama ?? record.drama,
          member: writer.edit(record.member, followed),
          status: writer.edit(
            record.status,
            authority?.status.value ?? record.status.value,
          ),
          progress: writer.edit(
            record.progress,
            followed ? authority?.progress.value : null,
          ),
          known: max(record.known, authority?.known ?? 0),
          read: record.read == null && authority?.read == null
              ? null
              : max(record.read ?? 0, authority?.read ?? 0),
        );
      }
      result[id] = record;
    }
    if (result.length > LanDocument.limit ||
        result.values.where((record) => record.followed).length > 20000) {
      throw StateError('合併後的追劇記錄超過儲存上限，請先整理追劇清單');
    }
    _checkSync(ticket, remote);
    if (store.lanDocument.hashFor(sources) != localBase) {
      throw StateError('本機記錄剛剛更新，請重新同步或預覽');
    }
    return LanPreview(
      operation: lanID(),
      mode: mode,
      connection: remote,
      epoch: store.profileEpoch,
      sources: sources,
      localBase: localBase,
      remoteBase: remoteBase,
      result: result,
      localChanges: result.values
          .where((record) => localRecords[record.id]?.hash != record.hash)
          .toList(),
      remoteChanges: result.values
          .where((record) => hashes[record.id] != record.hash)
          .toList(),
      localCount: LanChangeCount.between(localRecords, result),
      remoteCount: LanChangeCount.between(remoteRecords, result),
      skipped:
          localDocument.records.length - localRecords.length + remoteSkipped,
    );
  }

  Future<void> _commitSync(
    LanPreview preview,
    int ticket, {
    required bool automatic,
  }) async {
    final remote = preview.connection;
    _checkSync(ticket, remote);
    if (preview.epoch != store.profileEpoch ||
        DateTime.now().difference(preview.created) >
            const Duration(minutes: 2) ||
        store.lanDocument.hashFor(preview.sources) != preview.localBase ||
        !_scope(remote).containsAll(preview.sources)) {
      throw StateError('預覽已過期或記錄已變更，請重新預覽');
    }
    var remoteSaved = false;
    var remoteCommitRequested = false;
    var localSaved = false;
    var began = false;
    final operation = preview.operation;
    final finalHash = LanDocument(
      replica: store.lanDocument.replica,
      records: preview.result,
    ).hashFor(preview.sources);
    try {
      if (preview.remoteChanges.isNotEmpty) {
        syncMessage = '正在向對方傳送差異';
        _notify();
        await _request('sync/begin', {
          'operation': operation,
          'base': preview.remoteBase,
          'finalHash': finalHash,
          'sources': preview.sources.toList(),
          'count': preview.remoteChanges.length,
          'automatic': automatic,
        }, owner: 'sync');
        began = true;
        var start = 0;
        for (final batch in _lanRecordBatches(preview.remoteChanges)) {
          _checkSync(ticket, remote);
          final end = start + batch.length;
          await _request('sync/chunk', {
            'operation': operation,
            'offset': start,
            'records': batch.map((record) => record.toJson()).toList(),
          }, owner: 'sync');
          syncMessage = '正在同步 $end / ${preview.remoteChanges.length}';
          _notify();
          start = end;
        }
        _checkSync(ticket, remote);
        if (store.lanDocument.hashFor(preview.sources) != preview.localBase) {
          throw StateError('本機記錄已變更，此批尚未提交，請重新同步');
        }
        try {
          remoteCommitRequested = true;
          final saved = await _request('sync/commit', {
            'operation': operation,
          }, owner: 'sync');
          if (lanMap(saved['receipt'])['hash'] != finalHash) {
            throw StateError('無法確認對方儲存的版本');
          }
          remoteSaved = true;
        } catch (_) {
          final saved = await _request('sync/receipt', {
            'operation': operation,
          }, owner: 'sync');
          if (saved['receipt'] == null ||
              lanMap(saved['receipt'])['hash'] != finalHash) {
            rethrow;
          }
          remoteSaved = true;
        }
      }
      _checkSync(ticket, remote);
      syncMessage = remoteSaved ? '對方已儲存，正在儲存本機記錄' : '正在儲存本機記錄';
      _notify();
      if (preview.localChanges.isNotEmpty) {
        await store.applyLanRecords(
          operation: operation,
          base: preview.localBase,
          sources: preview.sources,
          records: preview.localChanges,
          epoch: preview.epoch,
          isCurrent: () =>
              ticket == _syncTicket &&
              connection == remote &&
              (!automatic || autoSync && remote.autoSync),
        );
      }
      localSaved = true;
      _checkSync(ticket, remote);
      lastSync = DateTime.now();
      lastLocalCount = preview.localCount;
      lastRemoteCount = preview.remoteCount;
      skipped = preview.skipped;
      final conflicts = preview.result.values.fold<int>(
        0,
        (count, record) => count + record.conflicts,
      );
      syncMessage = conflicts == 0 ? '雙方記錄已同步' : '記錄已同步 · $conflicts 項衝突待處理';
      error = null;
      unawaited(
        _request('status', {
          'synced': operation,
          'hash': finalHash,
        }).catchError((Object _) => <String, dynamic>{}),
      );
      if (automatic &&
          autoSync &&
          remote.autoSync &&
          !_disposed &&
          connection == remote &&
          !_librarySyncing) {
        _librarySyncing = true;
        try {
          await _syncPeerLibrary(remote);
        } catch (failure) {
          syncMessage = '記錄已同步 · 函式庫同步失敗：$failure';
          error = failure.toString();
        } finally {
          _librarySyncing = false;
        }
      }
    } catch (failure) {
      if (began && connection == remote) {
        await _request('sync/cancel', {
          'operation': operation,
        }).catchError((Object _) => <String, dynamic>{});
      }
      if (remoteSaved) {
        throw StateError(
          (localSaved ? '雙方記錄已儲存，但連線狀態已變更。' : '對方已儲存，本機尚未儲存；再次合併可補齊。') +
              failure.toString(),
        );
      }
      if (remoteCommitRequested) {
        throw StateError('尚未確認對方是否儲存；重新連線後再次合併可補齊，本機原記錄會保留。$failure');
      }
      rethrow;
    }
    _notify();
  }

  Future<void> _syncPeerLibrary(LanConnection remote) async {
    final epoch = store.profileEpoch;
    if (remote.mediaCatalog < 2 || remote.fileTransfer < 1) {
      syncMessage = '對方設備的函式庫協議版本過舊，已略過函式庫同步';
      _notify();
      return;
    }
    if (!store.canDownload ||
        _fileTransferActive ||
        _fileTransferBatchOwner != null ||
        _disposed ||
        connection != remote) {
      return;
    }
    syncMessage = '正在同步對方函式庫（影片與封面）';
    final deadline = DateTime.now().add(const Duration(minutes: 12));
    _notify();
    var after = '';
    var snapshot = '';
    final saved = store.lanSettings;
    if (lanText(saved['syncLibraryPeer'] ?? '', 32) == remote.peer.id) {
      after = lanText(saved['syncLibraryAfter'] ?? '', 512, empty: true);
      snapshot = lanText(saved['syncLibrarySnapshot'] ?? '', 32, empty: true);
    }
    var pages = 0;
    var coverFailures = 0;
    var seasonFailures = 0;
    while (pages < 40) {
      pages++;
      if (DateTime.now().isAfter(deadline)) {
        syncMessage = '函式庫同步已中止（超過 12 分鐘），下次同步會續傳';
        _notify();
        return;
      }
      syncMessage = '正在同步對方函式庫（第 $pages / 40 頁）';
      _notify();
      final Map<String, dynamic> data;
      try {
        data = await readIndexedDownloads(
          snapshot: snapshot,
          after: after,
        ).timeout(const Duration(seconds: 20));
      } on TimeoutException {
        syncMessage = '函式庫同步中止：對方回應逾時，可稍後重新同步';
        _notify();
        return;
      }
      if (_disposed || connection != remote || store.profileEpoch != epoch) {
        if (connection != remote) {
          syncMessage = '函式庫同步已中止：與對方連線中斷';
          _notify();
        }
        return;
      }
      final rows = (data['items'] as List? ?? const <Object?>[])
          .map(lanMap)
          .toList();
      var index = 0;
      while (index < rows.length) {
        if (_disposed || connection != remote) break;
        if (DateTime.now().isAfter(deadline)) {
          syncMessage = '函式庫同步已中止（超過 12 分鐘），下次同步會續傳';
          _notify();
          return;
        }
        final batch = rows.sublist(index, min(index + 2, rows.length));
        index += batch.length;
        final results = await Future.wait(
          batch.map((row) => _syncPeerRow(remote, row, epoch)),
        );
        for (final result in results) {
          if (result.$1) coverFailures++;
          if (result.$2) seasonFailures++;
        }
      }
      if (connection != remote && !_disposed) {
        syncMessage = '函式庫同步已中止：與對方連線中斷';
        _notify();
        return;
      }
      final next = lanText(data['next'] ?? '', 512, empty: true);
      snapshot = lanText(data['snapshot'] ?? '', 32, empty: true);
      if (next.isEmpty) break;
      after = next;
      await store.saveLanSettings({
        ...store.lanSettings,
        'syncLibraryPeer': remote.peer.id,
        'syncLibraryAfter': after,
        'syncLibrarySnapshot': snapshot,
      });
    }
    await store.saveLanSettings({
      ...store.lanSettings,
      'syncLibraryPeer': '',
      'syncLibraryAfter': '',
      'syncLibrarySnapshot': '',
    });
    final incomplete = coverFailures + seasonFailures;
    syncMessage = incomplete > 0 ? '雙方記錄已同步；$incomplete 部未完成，可重試同步' : '雙方記錄已同步';
    _notify();
  }

  Future<(bool, bool)> _syncPeerRow(
    LanConnection remote,
    Map<String, dynamic> row,
    int epoch,
  ) async {
    final drama = lanDrama(row['drama']);
    if (!store.allowsSource(drama.source) ||
        !remote.sources.contains(drama.source)) {
      return (false, false);
    }
    var coverFailed = false;
    try {
      await _syncPeerCover(remote, drama);
    } catch (_) {
      coverFailed = true;
    }
    if (intValue(row['count']) <= 0) return (coverFailed, false);
    bool cancelled() =>
        _disposed || connection != remote || store.profileEpoch != epoch;
    var seasonFailed = false;
    for (var attempt = 0; attempt < 2 && !seasonFailed; attempt++) {
      if (cancelled()) return (coverFailed, seasonFailed);
      try {
        await receiveCompletedSeason(
          drama,
          move: false,
          cancelled: cancelled,
          onProgress: (_) {},
        ).timeout(const Duration(minutes: 4));
        break;
      } catch (_) {
        seasonFailed = attempt == 1;
      }
    }
    return (coverFailed, seasonFailed);
  }

  Future<void> _syncPeerCover(LanConnection remote, Drama drama) async {
    final result = await _request('covers/fetch', {
      'drama': lanCompactDrama(drama).toJson(),
    }, timeoutMs: 30000);
    if (lanMap(result)['found'] != true) {
      await repository
          .cover(drama)
          .timeout(const Duration(seconds: 30))
          .catchError((Object _) => '');
      return;
    }
    final encoded = lanText(lanMap(result)['data'] ?? '', 760000, empty: true);
    if (encoded.isEmpty) return;
    await _native('coverSyncInstall', {
      'drama': lanCompactDrama(drama).toJson(),
      'coverData': encoded,
    });
  }

  Set<String> _receiveScope(Map<String, dynamic> body, LanConnection remote) {
    final sources = lanSources(body['sources']);
    if (sources.isEmpty || !_scope(remote).containsAll(sources)) {
      throw StateError('同步範圍超出雙方目前的站源權限');
    }
    return sources;
  }

  Future<Map<String, dynamic>> _receiveSync(
    String path,
    Map<String, dynamic> body,
    LanConnection remote,
  ) async {
    final document = store.lanDocument;
    if (path == 'sync/summary') {
      final sources = _receiveScope(body, remote);
      final base = document.hashFor(sources);
      if (body['base'] != null && body['base'] != base) {
        throw StateError('對方記錄剛剛變更，請重新同步');
      }
      final offset = body['offset'];
      final records =
          document.records.values
              .where((record) => sources.contains(record.drama.source))
              .toList()
            ..sort((a, b) => a.id.compareTo(b.id));
      if (offset is! int || offset < 0 || offset > records.length) {
        throw const FormatException('同步分頁無效');
      }
      final end = min(offset + 128, records.length);
      return {
        'base': base,
        'items': {
          for (final record in records.sublist(offset, end))
            record.id: record.hash,
        },
        'next': end < records.length ? end : null,
        'skipped': document.records.length - records.length,
      };
    }
    if (path == 'sync/records') {
      final sources = _receiveScope(body, remote);
      if (document.hashFor(sources) != body['base']) {
        throw StateError('對方記錄剛剛變更，請重新同步');
      }
      final ids = body['ids'];
      if (ids is! List ||
          ids.isEmpty ||
          ids.length > 16 ||
          ids.toSet().length != ids.length) {
        throw const FormatException('同步分批範圍無效');
      }
      final records = <Map<String, dynamic>>[];
      var bytes = 0;
      for (final id in ids) {
        final record = document.records[id];
        if (record == null || !sources.contains(record.drama.source)) {
          throw StateError('分集記錄已變更，請重新同步');
        }
        final row = record.toJson();
        final size = utf8.encode(jsonEncode(row)).length + 1;
        if (size > 512 * 1024) throw StateError('單筆同步記錄過大，請先處理記錄衝突');
        if (records.isNotEmpty && bytes + size > 640 * 1024) break;
        records.add(row);
        bytes += size;
      }
      return {'records': records};
    }
    final operation = lanText(body['operation'], 32);
    if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(operation)) {
      throw const FormatException('同步操作識別碼無效');
    }
    final receipt = store.lanReceipt(operation);
    if (path == 'sync/receipt') return {'receipt': receipt};
    if (path == 'sync/cancel') {
      if (_incomingSync?.operation == operation) {
        _incomingSync = null;
        syncMessage = '同步已取消，已儲存的記錄會保留';
        _notify();
      }
      return {'receipt': receipt};
    }
    if (receipt != null) return {'receipt': receipt};
    if (path == 'sync/begin') {
      if (_syncing || _manual) throw StateError('對方正在執行同步，請稍後重試');
      if (_incomingSync != null && _incomingSync!.operation != operation) {
        throw StateError('對方正在接收其他同步批次');
      }
      final sources = _receiveScope(body, remote);
      final count = body['count'];
      final base = lanText(body['base'], 64);
      final finalHash = lanText(body['finalHash'], 64);
      if (count is! int ||
          count < 1 ||
          count > LanDocument.limit ||
          document.hashFor(sources) != base) {
        throw StateError('對方記錄已變更或批次數量無效，請重新同步');
      }
      if (body['automatic'] == true && !autoSync) throw StateError('對方已暫停自動同步');
      _incomingSync ??= _LanIncomingSync(
        operation: operation,
        base: base,
        finalHash: finalHash,
        sources: sources,
        remote: remote,
        count: count,
        automatic: body['automatic'] == true,
      );
      syncMessage = '正在接收差異記錄';
      _notify();
      return {'ready': true};
    }
    final pending = _incomingSync;
    if (pending == null ||
        pending.operation != operation ||
        pending.remote != remote) {
      throw StateError('接收批次已失效，請重新同步');
    }
    pending.updated = DateTime.now();
    if (pending.automatic && !autoSync) {
      _incomingSync = null;
      throw StateError('自動同步已暫停');
    }
    if (path == 'sync/chunk') {
      final rows = body['records'];
      final offset = body['offset'];
      if (rows is! List ||
          rows.isEmpty ||
          rows.length > 16 ||
          offset is! int ||
          offset < 0 ||
          offset > pending.records.length) {
        throw const FormatException('同步分批順序無效');
      }
      final records = rows.map(LanRecord.fromJson).toList();
      if (offset < pending.records.length) {
        if (records.any(
          (record) => pending.records[record.id]?.hash != record.hash,
        )) {
          throw const FormatException('重複同步的內容不一致');
        }
        return {'received': pending.records.length};
      }
      for (final record in records) {
        if (!pending.sources.contains(record.drama.source) ||
            pending.records.containsKey(record.id)) {
          throw const FormatException('同步記錄重複或超出範圍');
        }
        pending.records[record.id] = record;
      }
      pending.bytes += utf8.encode(jsonEncode(rows)).length;
      if (pending.bytes > 12 * 1024 * 1024 ||
          pending.records.length > pending.count) {
        _incomingSync = null;
        throw StateError('接收記錄超過儲存上限，原記錄已保留');
      }
      syncMessage = '正在接收 ${pending.records.length} / ${pending.count}';
      _notify();
      return {'received': pending.records.length};
    }
    if (path == 'sync/commit') {
      if (pending.records.length != pending.count ||
          document.hashFor(pending.sources) != pending.base ||
          !_scope(remote).containsAll(pending.sources)) {
        _incomingSync = null;
        throw StateError('本機記錄已變更或批次不完整，原記錄已保留');
      }
      final next = document.copy();
      for (final record in pending.records.values) {
        final old = document.records[record.id];
        if (old != null) {
          for (final field in old.fields.entries) {
            final incoming = record.fields[field.key]!;
            if (lanJSON(field.value.merge(incoming).toJson()) !=
                lanJSON(incoming.toJson())) {
              throw StateError('同步版本未包含本機的最新修改，請重新合併');
            }
          }
        }
        next.records[record.id] = record;
      }
      if (next.hashFor(pending.sources) != pending.finalHash) {
        throw StateError('同步結果與預覽版本不一致');
      }
      final count = LanChangeCount.between(document.records, next.records);
      pending.committing = true;
      await store.applyLanRecords(
        operation: operation,
        base: pending.base,
        sources: pending.sources,
        records: pending.records.values,
        epoch: _sessionEpoch,
        isCurrent: () =>
            identical(_incomingSync, pending) &&
            connection == remote &&
            (!pending.automatic || autoSync),
      );
      if (connection != remote || store.profileEpoch != _sessionEpoch) {
        throw StateError('記錄已儲存，連線狀態已變更');
      }
      if (identical(_incomingSync, pending)) _incomingSync = null;
      lastSync = DateTime.now();
      lastLocalCount = count;
      syncMessage = '本機已保存，等待雙方同步完成';
      _notify();
      return {'receipt': store.lanReceipt(operation)};
    }
    throw StateError('不支持此同步操作');
  }
}
