part of 'lan_controller.dart';

extension LanFileTransfer on LanController {
  Future<LanSeasonResult> receiveCompletedSeason(
    Drama drama, {
    required bool move,
    required bool Function() cancelled,
    required void Function(LanSeasonProgress) onProgress,
  }) async {
    final remote = connection;
    final epoch = store.profileEpoch;
    bool current() =>
        !_disposed &&
        receiving &&
        connection == remote &&
        store.profileEpoch == epoch &&
        store.canDownload &&
        store.allowsSource(drama.source) &&
        !cancelled();
    if (remote == null ||
        remote.fileTransfer < 1 ||
        _fileTransferActive ||
        _fileTransferBatchOwner != null ||
        !current()) {
      throw StateError('請連線並等待目前傳輸結束');
    }
    final owner = Object();
    _fileTransferBatchOwner = owner;
    try {
      final journal = LanSeasonJournal(
        store,
        'lan-season-v1:${jsonEncode([store.profile.id, remote.peer.id, drama.source, drama.id, move])}',
      );
      final savedJobs = await journal.restore(drama);
      final freshJobs = await readCompletedSeason(
        drama,
        cancelled: () => !current(),
      );
      if (!current()) throw StateError('已取消或連線已變更，尚未開始傳輸');
      final jobs = <String, DownloadJob>{
        for (final job in savedJobs) job.id: job,
        for (final job in freshJobs) job.id: job,
      }.values.toList();
      if (jobs.isEmpty) throw StateError('此季沒有可傳輸的已完成下載');
      await journal.save(jobs);
      final remaining = {for (final job in jobs) job.id: job};
      final local = await repository.downloads();
      final result = await transferSeasonFiles(
        jobs,
        local: local,
        checkpoint: (entry) async {
          if (entry.state != LanSeasonEntryState.failed) {
            remaining.remove(entry.job.id);
            await journal.complete(entry.job.id);
          }
        },
        move: move,
        current: current,
        onProgress: onProgress,
        receive: (job, progress) => _receiveCompletedFile(
          job,
          move: move,
          onProgress: progress,
          cancelled: () => !current(),
          owner: owner,
        ),
      );
      if (remaining.isEmpty) await journal.clear();
      return LanSeasonResult(
        result.entries,
        result.total,
        result.stopped,
        notice: journal.warning,
      );
    } finally {
      if (identical(_fileTransferBatchOwner, owner)) {
        _fileTransferBatchOwner = null;
      }
    }
  }

  Future<Map<String, dynamic>> _prepareFileTransfer(
    Map<String, dynamic> body,
    LanConnection remote,
    String host,
  ) async {
    final data = await _shareDownload(body, remote, host);
    if (data['found'] != true) throw StateError('對方檔案已移除或無法分享');
    final token = lanText(data['token'], 32);
    try {
      final intent = LanPlaybackIntent.fromJson(body['intent']);
      final jobs = await repository.downloads();
      final job =
          intent.completedDownload(jobs) ??
          (throw StateError('已完成影片已變更或分集不唯一'));
      final info = await repository.downloadTransfer('describe', id: job.id);
      final share = _downloadShares[token];
      if (share == null || connection != remote || !store.canDownload) {
        throw StateError('裝置連線已變更');
      }
      share.fileTransfer = info;
      share.moveAllowed = body['move'] == true;
      return {...data, ...info};
    } catch (_) {
      await _releaseDownloadShare(token);
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _commitFileMove(
    Map<String, dynamic> body,
    LanConnection remote,
  ) async {
    final token = lanText(body['token'], 32);
    final share = _downloadShares[token];
    final expected = share?.fileTransfer;
    if (share == null ||
        share.remote != remote ||
        !share.moveAllowed ||
        expected == null ||
        !store.canDownload ||
        !store.allowsSource(share.source) ||
        body['digest'] != expected['digest']) {
      throw StateError('搬移憑證無效或已過期');
    }
    final id = lanText(expected['id'], 512);
    final current = await repository.downloadTransfer('describe', id: id);
    if (current['digest'] != expected['digest'] ||
        current['version'] != expected['version'] ||
        connection != remote ||
        !store.canDownload) {
      throw StateError('來源檔案已改變，已保留');
    }
    await _releaseDownloadShare(token);
    final result = await repository.controlDownloadBatch(
      'remove',
      [id],
      expectedVersions: {id: lanText(expected['version'], 128)},
    );
    if (!result.completed.contains(id)) throw StateError('來源仍在使用或刪除失敗，已保留本機副本');
    return {'removed': true};
  }

  Future<String> receiveCompletedFile(
    DownloadJob job, {
    required bool move,
    required void Function(int, int) onProgress,
    required bool Function() cancelled,
  }) async {
    return (await _receiveCompletedFile(
      job,
      move: move,
      onProgress: onProgress,
      cancelled: cancelled,
    )).message;
  }

  Future<LanFileTransferReceipt> _receiveCompletedFile(
    DownloadJob job, {
    required bool move,
    required void Function(int, int) onProgress,
    required bool Function() cancelled,
    Object? owner,
  }) async {
    final remote = connection;
    final epoch = store.profileEpoch;
    bool valid() =>
        !_disposed &&
        receiving &&
        connection == remote &&
        store.profileEpoch == epoch &&
        store.canDownload &&
        store.allowsSource(job.drama.source) &&
        !cancelled();
    if (remote == null ||
        remote.fileTransfer < 1 ||
        _fileTransferActive ||
        (_fileTransferBatchOwner != null &&
            !identical(owner, _fileTransferBatchOwner)) ||
        !valid()) {
      throw StateError('請更新並連線兩端應用，且等待目前傳輸結束');
    }
    _fileTransferActive = true;
    String? token, localID;
    var saved = false;
    try {
      final data = await _request('media/transfer/prepare', {
        'move': move,
        'intent': LanPlaybackIntent(
          drama: job.drama,
          episodeID: job.episode.id,
          episode: job.episode.number,
          position: 0,
        ).toJson(),
      }, timeoutMs: 45000);
      token = lanText(data['token'], 32);
      final file = lanText(data['file'], 128);
      final digest = lanText(data['digest'], 64);
      final size = intValue(data['size']);
      if (!valid() ||
          data['secure'] != true ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(digest) ||
          !RegExp(r'^[a-zA-Z0-9._-]+\.mp4$').hasMatch(file) ||
          size < 32) {
        throw StateError('區網檔案資訊無效');
      }
      final opened = await _native('mediaOpen', {
        'token': token,
        'deviceId': remote.peer.id,
        'pin': remote.peer.pin,
        'address': remote.address,
        'mediaFile': file,
      });
      if (!valid()) throw StateError('傳輸已取消');
      _remoteLeases.add(token, remote);
      final started = await repository.downloadTransfer(
        'begin',
        job: job,
        transfer: {
          'url': opened['url'],
          'digest': digest,
          'size': size,
          'peer': remote.peer.id,
        },
      );
      localID = lanText(started['id'], 512);
      while (valid()) {
        _markMediaActivity();
        final status = await repository.downloadTransfer('status', id: localID);
        onProgress(intValue(status['bytes']), intValue(status['total']));
        if (status['state'] == 'completed') {
          saved = true;
          break;
        }
        if (!{'downloading', 'verifying'}.contains(status['state'])) {
          throw StateError('傳輸未完成，來源檔案已保留；重新操作可接續傳輸');
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
      if (!saved) throw StateError('傳輸已取消或連線已變更，來源檔案已保留');
      if (!move) return const LanFileTransferReceipt('複製完成，影片已加入本機下載');
      if (!valid()) {
        return const LanFileTransferReceipt('本機已完整保存；連線已變更，來源檔案已保留');
      }
      try {
        final committed = await _request('media/transfer/commit', {
          'token': token,
          'digest': digest,
        }, timeoutMs: 45000);
        if (committed['removed'] == true) {
          return const LanFileTransferReceipt(
            '搬移完成，影片已加入本機下載',
            sourceRemoved: true,
          );
        }
      } catch (_) {
        return const LanFileTransferReceipt('本機已完整保存；來源刪除未確認，請重新整理對方清單');
      }
      return const LanFileTransferReceipt('本機已完整保存，來源檔案已保留');
    } finally {
      if (!saved && localID != null) {
        await repository
            .controlDownloads('pause', id: localID)
            .catchError((Object _) {});
      }
      if (token != null) {
        await releaseDownloadedPlayback(
          'lan-media:$token',
        ).catchError((Object _) {});
        await _native('mediaClose', {
          'token': token,
        }).catchError((Object _) => <String, dynamic>{});
        if (connection == remote && receiving) {
          await _request('media/release', {
            'token': token,
          }, timeoutMs: 2000).catchError((Object _) => <String, dynamic>{});
        }
      }
      _fileTransferActive = false;
    }
  }
}
