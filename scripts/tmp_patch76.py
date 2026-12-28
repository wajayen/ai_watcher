import pathlib

pb = pathlib.Path('lib/lan_playback.dart')
t = pb.read_text(encoding='utf-8')
old = """      final ready = await _waitPlayback(
        id,
        'prepared',
        valid,
        const Duration(seconds: 75),
      );"""
assert t.count(old) == 1
t = t.replace(old, """      final ready = await _waitPlayback(
        id,
        'prepared',
        valid,
        const Duration(seconds: 75),
        stage: '等待對方準備',
        totalSeconds: 75,
      );""")
old2 = """      await _waitPlayback(id, 'playing', valid, const Duration(seconds: 50));"""
assert t.count(old2) == 1
t = t.replace(old2, """      await _waitPlayback(
        id,
        'playing',
        valid,
        const Duration(seconds: 50),
        stage: '等待對方開始播放',
        totalSeconds: 50,
      );""")
old3 = """  Future<Map<String, dynamic>> _waitPlayback(
    String id,
    String goal,
    bool Function() valid,
    Duration timeout,
  ) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      if (!valid()) throw StateError('推送已取消，本機會繼續播放');
      final response = await _request('play/status', {'id': id}, owner: 'play');
      if (response['state'] == goal) return response;
      if (response['state'] == 'failed' || response['state'] == 'cancelled') {
        throw StateError(response['message'] as String? ?? '對方無法完成播放');
      }
      await Future<void>.delayed(const Duration(milliseconds: 650));
    }
    throw StateError('等待對方播放逾時，本機會繼續播放');
  }"""
assert t.count(old3) == 1
t = t.replace(old3, """  Future<Map<String, dynamic>> _waitPlayback(
    String id,
    String goal,
    bool Function() valid,
    Duration timeout, {
    required String stage,
    required int totalSeconds,
  }) async {
    final start = DateTime.now();
    final deadline = start.add(timeout);
    var lastReported = 0;
    while (DateTime.now().isBefore(deadline)) {
      if (!valid()) throw StateError('推送已取消，本機會繼續播放');
      final response = await _request('play/status', {'id': id}, owner: 'play');
      if (response['state'] == goal) return response;
      if (response['state'] == 'failed' || response['state'] == 'cancelled') {
        throw StateError(response['message'] as String? ?? '對方無法完成播放');
      }
      final elapsed = DateTime.now().difference(start).inSeconds;
      if (elapsed - lastReported >= 5) {
        lastReported = elapsed;
        pushMessage = '$stage $elapsed/$totalSeconds 秒';
        _notify();
      }
      await Future<void>.delayed(const Duration(milliseconds: 650));
    }
    throw StateError('等待對方播放逾時，本機會繼續播放');
  }""")
pb.write_text(t, encoding='utf-8')

ft = pathlib.Path('lib/lan_file_transfer.dart')
s = ft.read_text(encoding='utf-8')
old4 = """      localID = lanText(started['id'], 512);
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
      }"""
assert s.count(old4) == 1
s = s.replace(old4, """      localID = lanText(started['id'], 512);
      var resumed = false;
      while (valid()) {
        _markMediaActivity();
        final status = await repository.downloadTransfer('status', id: localID);
        onProgress(intValue(status['bytes']), intValue(status['total']));
        if (status['state'] == 'completed') {
          saved = true;
          break;
        }
        if (status['state'] == 'failed' && !resumed) {
          resumed = true;
          onPhase?.call('斷點接續');
          final again = await repository.downloadTransfer(
            'begin',
            job: job,
            transfer: {
              'url': opened['url'],
              'digest': digest,
              'size': size,
              'peer': remote.peer.id,
            },
          );
          localID = lanText(again['id'], 512);
          continue;
        }
        if (!{'downloading', 'verifying'}.contains(status['state'])) {
          throw StateError('傳輸未完成，來源檔案已保留；重新操作可接續傳輸');
        }
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }""")
ft.write_text(s, encoding='utf-8')
print('patched lan_playback.dart + lan_file_transfer.dart')
