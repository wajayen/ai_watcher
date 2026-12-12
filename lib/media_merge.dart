part of 'media_library.dart';

bool _ordinaryMergeEpisode(Episode episode) =>
    episode.number < 1000000 &&
    !RegExp(
      r'(特別|特别|番外|花絮|special|bonus|(^|[^a-z])sp[0-9])',
      caseSensitive: false,
    ).hasMatch(episode.title);

bool _sourceOrderedMerge(List<DownloadJob> jobs) =>
    jobs.isNotEmpty &&
    jobs.every(
      (job) =>
          job.episode.sequenceOrder > 0 &&
          job.episode.sequenceRevision.isNotEmpty,
    ) &&
    jobs.map((job) => job.episode.sequenceRevision).toSet().length == 1;

List<DownloadJob> continuousMergeJobs(List<DownloadJob> selected) {
  final jobs = List<DownloadJob>.of(selected);
  if (jobs.length < 2 ||
      jobs.length > 10000 ||
      jobs.any((job) => !job.completed) ||
      jobs.map((job) => job.drama.id).toSet().length != 1 ||
      jobs.map((job) => job.episode.identity).toSet().length != jobs.length) {
    throw AppFailure('請選擇同一部劇的 2 至 10000 集已下載影片，分集不可重複');
  }
  final sourceOrder = _sourceOrderedMerge(jobs);
  if (!sourceOrder &&
      !jobs.every(
        (job) =>
            _ordinaryMergeEpisode(job.episode) &&
            job.episode.sequenceOrder == 0,
      )) {
    throw AppFailure('缺少一致的來源分集順序，請連網更新分集資訊後再合併', code: 'merge_order_unknown');
  }
  jobs.sort(
    (a, b) => sourceOrder
        ? a.episode.sequenceOrder.compareTo(b.episode.sequenceOrder)
        : a.episode.number.compareTo(b.episode.number),
  );
  final missing = <int>[];
  for (var i = 1; i < jobs.length; i++) {
    final previous = sourceOrder
        ? jobs[i - 1].episode.sequenceOrder
        : jobs[i - 1].episode.number;
    final current = sourceOrder
        ? jobs[i].episode.sequenceOrder
        : jobs[i].episode.number;
    if (current <= previous) throw AppFailure('分集順序重複，請更新分集資訊後再合併');
    for (
      var number = previous + 1;
      number < current && missing.length < 12;
      number++
    ) {
      missing.add(number);
    }
    if (sourceOrder &&
        _ordinaryMergeEpisode(jobs[i - 1].episode) &&
        _ordinaryMergeEpisode(jobs[i].episode) &&
        jobs[i].episode.number > jobs[i - 1].episode.number + 1) {
      throw AppFailure('分集不連續，請補齊第 ${jobs[i - 1].episode.number + 1} 集後再合併');
    }
  }
  if (missing.isNotEmpty) {
    throw AppFailure(
      sourceOrder
          ? '來源分集清單中缺少第 ${missing.join('、')} 筆選集，請補齊後再合併'
          : '分集不連續，缺少第 ${missing.join('、')}${missing.length == 12 ? '…' : ''} 集，請補齊後再合併',
    );
  }
  return jobs;
}

String _mergeDigest(Object value) =>
    sha256.convert(utf8.encode(jsonEncode(value))).toString();

extension MediaMergeOperations on MediaLibrary {
  Future<List<DownloadJob>> orderedMergeJobs(List<DownloadJob> selected) async {
    try {
      return continuousMergeJobs(selected);
    } on AppFailure catch (error) {
      if (error.code != 'merge_order_unknown') rethrow;
    }
    final epoch = store.profileEpoch;
    final detail = await repository.detail(selected.first.drama);
    if (epoch != store.profileEpoch || !store.canDownload) {
      throw AppFailure('使用者已切換，請重新操作');
    }
    final sequence = {
      for (final episode in detail.episodes) episode.identity: episode,
    };
    final checked = <DownloadJob>[];
    for (final job in selected) {
      final episode = sequence[job.episode.identity];
      if (episode == null ||
          episode.sequenceOrder <= 0 ||
          episode.sequenceRevision.isEmpty) {
        throw AppFailure('來源分集清單無法核對既有影片，原分集已保留');
      }
      checked.add(
        job.withEpisode(
          Episode({
            ...job.episode.raw,
            'sequenceOrder': episode.sequenceOrder,
            'sequenceRevision': episode.sequenceRevision,
          }, job.episode.number),
        ),
      );
    }
    return continuousMergeJobs(checked);
  }

  Future<LocalMediaItem> merge(List<DownloadJob> selected) async {
    final jobs = await orderedMergeJobs(selected);
    return _task(
      '準備合併',
      (temporary) => _mergeFiles(
        jobs,
        temporary,
        'merged-${DateTime.now().microsecondsSinceEpoch}',
      ),
      sources: {jobs.first.drama.source},
    );
  }

  Future<LocalMediaItem> _mergeQueued(MergeQueueJob task) => _task(
    '還原合併進度',
    (temporary) async {
      final existing = _items
          .where(
            (item) =>
                item.id == task.outputId &&
                item.merged &&
                item.decodeVerified &&
                item.processingSchema >= 5,
          )
          .firstOrNull;
      if (existing != null &&
          existing.drama.id == task.drama.id &&
          listEquals(existing.episodes, task.episodes) &&
          await File(fileFor(existing)).exists() &&
          await File(fileFor(existing)).length() == existing.bytes) {
        return existing;
      }
      final current = {
        for (final job in await repository.downloads()) job.id: job,
      };
      _check();
      final jobs = <DownloadJob>[];
      for (final id in task.jobIds) {
        final job = current[id];
        if (job == null ||
            !job.completed ||
            _sourceVersion(job) != task.versions[id]) {
          throw AppFailure('原分集已刪除、重新下載或尚未完成，請重新建立合併工作；已儲存的處理進度會保留');
        }
        jobs.add(job);
      }
      return _mergeFiles(
        task.orderMode == 'source' ? jobs : continuousMergeJobs(jobs),
        temporary,
        task.outputId,
      );
    },
    workspace: task.id,
    sources: {task.drama.source},
  );

  Future<void> _decodeOutput(
    String file,
    double duration, {
    double base = .9,
    double weight = .09,
  }) async {
    _check();
    status = '完整解碼驗證成品';
    notifyListeners();
    await executor.run(
      mediaDecodeArguments(file),
      duration: duration,
      progress: (value) {
        progress = base + weight * value;
        notifyListeners();
      },
    );
    _check();
  }

  Future<LocalMediaItem> _mergeFiles(
    List<DownloadJob> jobs,
    Directory temporary,
    String id,
  ) async {
    final sources = <Object>[];
    for (final job in jobs) {
      _check();
      final plan = await repository.localPlayback(job.drama, job.episode);
      try {
        _check();
        if (plan == null || !plan.local) {
          throw AppFailure('第 ${job.episode.number} 集沒有完整的本機檔案');
        }
        final stat = await File(plan.url).stat();
        sources.add([
          job.id,
          _sourceVersion(job),
          job.episode.number,
          path.basename(plan.url),
          stat.size,
          stat.modified.microsecondsSinceEpoch,
          _mergeDigest(plan.decryptionKey),
        ]);
      } finally {
        if (plan != null) await repository.release(plan.session);
      }
    }
    final fingerprint = _mergeDigest(['merge-v5', sources]);
    final checkpointFile = File(path.join(temporary.path, 'checkpoint.json'));
    var checkpoint = <String, dynamic>{
      'fingerprint': fingerprint,
      'prepared': <String, dynamic>{},
      'normalized': <String, dynamic>{},
    };
    if (await checkpointFile.exists()) {
      if (await checkpointFile.length() > 8 * 1024 * 1024) {
        throw AppFailure('合併還原記錄過大，原始檔案已保留');
      }
      checkpoint = Map<String, dynamic>.from(
        jsonDecode(await checkpointFile.readAsString()) as Map,
      );
      if (['merge-v3', 'merge-v4'].any(
        (version) =>
            checkpoint['fingerprint'] == _mergeDigest([version, sources]),
      )) {
        checkpoint = {
          'fingerprint': fingerprint,
          'prepared': <String, dynamic>{},
          'normalized': <String, dynamic>{},
        };
      }
      if (checkpoint['fingerprint'] != fingerprint) {
        throw AppFailure('原分集或合併參數已變更，請取消此工作後重新加入；原始影片會保留');
      }
    }
    final originals = Map<String, dynamic>.from(
      checkpoint['prepared'] as Map? ?? {},
    );
    final parts = Map<String, dynamic>.from(
      checkpoint['normalized'] as Map? ?? {},
    );
    checkpoint['prepared'] = originals;
    checkpoint['normalized'] = parts;

    Future<void> saveCheckpoint() async {
      _check();
      await _writeText(checkpointFile, jsonEncode(checkpoint));
    }

    Future<MediaProbe?> restored(
      Map<String, dynamic> records,
      String key,
      String file,
    ) async {
      final raw = records[key];
      if (raw is! Map) return null;
      final stat = await File(file).stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size != raw['bytes'] ||
          stat.modified.microsecondsSinceEpoch != raw['modified']) {
        return null;
      }
      try {
        final saved = MediaProbe(
          Map<String, dynamic>.from(raw['probe'] as Map),
        );
        final probe = await executor.probe(file);
        _check();
        verifyMediaDuration(probe, saved.duration);
        if (probe.videoSignature != saved.videoSignature ||
            probe.audioSignature != saved.audioSignature ||
            probe.trackSignature != saved.trackSignature ||
            probe.attachmentSignature != saved.attachmentSignature) {
          return null;
        }
        return probe;
      } catch (_) {
        _check();
        return null;
      }
    }

    Future<void> record(
      Map<String, dynamic> records,
      String key,
      String file,
      MediaProbe probe,
    ) async {
      final stat = await File(file).stat();
      records[key] = {
        'bytes': stat.size,
        'modified': stat.modified.microsecondsSinceEpoch,
        'probe': probe.raw,
      };
      await saveCheckpoint();
    }

    final prepared = <String>[], probes = <MediaProbe>[];
    for (var i = 0; i < jobs.length; i++) {
      _check();
      final target = path.join(temporary.path, 'original-$i.mkv');
      var probe = await restored(originals, jobs[i].id, target);
      if (probe == null) {
        probe = await _prepare(
          jobs[i],
          target,
          .2 * i / jobs.length,
          .2 / jobs.length,
        );
        await record(originals, jobs[i].id, target, probe);
      }
      probes.add(probe);
      prepared.add(target);
    }
    final plan = MergePlan.create(probes);
    final planKey = _mergeDigest([
      plan.video.videoSignature,
      plan.audio?.audioSignature,
      probes.map((p) => [p.trackSignature, p.attachmentSignature]).toList(),
      plan.videoChanges,
      plan.audioChanges,
      plan.canonicalAac,
      plan.transportStream,
    ]);
    if (checkpoint['plan'] != planKey) {
      parts.clear();
      checkpoint['plan'] = planKey;
      await saveCheckpoint();
    }
    final normalized = <String>[];
    for (var i = 0; i < jobs.length; i++) {
      _check();
      status = plan.videoChanges[i]
          ? '統一第 ${jobs[i].episode.number} 集影片格式'
          : plan.audioChanges[i]
          ? '統一第 ${jobs[i].episode.number} 集音軌'
          : '保留第 ${jobs[i].episode.number} 集資料流';
      notifyListeners();
      final target = path.join(
        temporary.path,
        'part-$i.${plan.transportStream ? 'ts' : 'mkv'}',
      );
      var probe = await restored(parts, jobs[i].id, target);
      if (probe == null) {
        await executor.run(
          plan.normalizeArguments(prepared[i], target, probes[i], i),
          duration: probes[i].duration,
          progress: (value) {
            progress = .2 + .5 * (i + value) / jobs.length;
            notifyListeners();
          },
        );
        _check();
        probe = await executor.probe(target);
        _check();
        verifyMediaDuration(probe, probes[i].duration);
        await record(parts, jobs[i].id, target, probe);
      }
      normalized.add(target);
    }
    _check();
    status = '合併影片';
    notifyListeners();
    final list = File(path.join(temporary.path, 'concat.txt'));
    await list.writeAsString(
      'ffconcat version 1.0\n${normalized.map(concatFileLine).join('\n')}\n',
      flush: true,
    );
    final output = path.join(temporary.path, 'full.mkv');
    final duration = probes.fold<double>(
      0,
      (sum, probe) => sum + probe.duration,
    );
    await executor.run(
      [
        '-f',
        'concat',
        '-safe',
        '0',
        '-i',
        list.path,
        '-map',
        '0:V:0',
        '-map',
        '0:a?',
        '-map',
        '0:s?',
        '-map',
        '0:t?',
        '-c',
        'copy',
        '-avoid_negative_ts',
        'make_zero',
        output,
      ],
      duration: duration,
      progress: (value) {
        progress = .7 + value * .18;
        notifyListeners();
      },
    );
    _check();
    final checked = await executor.probe(output);
    verifyMediaDuration(checked, duration);
    if (checked.audioTracks.length != (plan.audio?.audioTracks.length ?? 0) ||
        checked.subtitles.length != probes.first.subtitles.length) {
      throw AppFailure('合併成品的音軌或字幕不完整，原始檔案已保留。');
    }
    if (probes.first.subtitles.isNotEmpty ||
        probes.first.audioTracks.length > 1) {
      if (checked.trackSignature != probes.first.trackSignature) {
        throw AppFailure('合併成品的音軌或字幕資訊不一致，原始檔案已保留。');
      }
    }
    if (plan.video.protectedVideo &&
        checked.videoSignature != plan.video.videoSignature) {
      throw AppFailure('合併成品的 HDR 或畫面格式不一致，原始檔案已保留。');
    }
    if (checked.attachmentSignature != probes.first.attachmentSignature) {
      throw AppFailure('合併成品的字幕字型附件不完整，原始檔案已保留。');
    }
    await _decodeOutput(output, checked.duration);
    final relative = path.join('library', id, 'full.mkv');
    final target = File(path.join(root!, relative));
    await target.parent.create(recursive: true);
    _check();
    final item = LocalMediaItem(
      id: id,
      drama: jobs.first.drama,
      file: relative,
      kind: 'merged',
      episodes: jobs.map((job) => job.episode.number).toList(),
      duration: checked.duration,
      bytes: await File(output).length(),
      created: DateTime.now(),
      videoTranscodes: plan.videoTranscodes,
      audioTranscodes: plan.audioTranscodes,
      decodeVerified: true,
      sourceVersion: fingerprint,
      processingSchema: 5,
    );
    final previous = List<LocalMediaItem>.of(_items);
    _items.removeWhere((item) => item.id == id);
    _items.add(item);
    try {
      _check();
      await _commitMediaFiles(files: {target: File(output)});
    } catch (_) {
      _items = previous;
      rethrow;
    }
    return item;
  }
}
