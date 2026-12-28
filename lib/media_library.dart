import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

import 'background_downloads.dart';
import 'download_mp4_worker.dart';
import 'app_shutdown.dart';
import 'background_work_monitor.dart';
import 'core_bridge.dart';
import 'local_store.dart';
import 'media_pipeline.dart';
import 'media_workspace.dart';
import 'app_diagnostics.dart';
import 'models.dart';
import 'movie_stream.dart';

part 'media_merge_queue.dart';
part 'media_merge.dart';
part 'media_exports.dart';
part 'media_health.dart';
part 'media_index.dart';
part 'media_file_commit.dart';

class LocalMediaItem {
  LocalMediaItem({
    required this.id,
    required this.drama,
    required this.file,
    required this.kind,
    required this.episodes,
    required this.duration,
    required this.bytes,
    required this.created,
    this.videoTranscodes = 0,
    this.audioTranscodes = 0,
    this.jobId = '',
    this.sourceVersion = '',
    this.decodeVerified = false,
    this.specialNumber = 0,
    this.processingSchema = 0,
  });
  final String id, file, kind, jobId, sourceVersion;
  final bool decodeVerified;
  final int specialNumber, processingSchema;
  bool get special => kind == 'special';
  final Drama drama;
  final List<int> episodes;
  final double duration;
  final int bytes, videoTranscodes, audioTranscodes;
  final DateTime created;
  bool get merged => kind == 'merged';
  Map<String, dynamic> toJson() => {
    'id': id,
    'drama': drama.toJson(),
    'file': file,
    'kind': kind,
    'episodes': episodes,
    'duration': duration,
    'bytes': bytes,
    'created': created.toIso8601String(),
    'videoTranscodes': videoTranscodes,
    'audioTranscodes': audioTranscodes,
    'jobId': jobId,
    'sourceVersion': sourceVersion,
    'decodeVerified': decodeVerified,
    'specialNumber': specialNumber,
    'processingSchema': processingSchema,
  };
  factory LocalMediaItem.fromJson(Map<String, dynamic> value) {
    final file = value['file'] as String;
    if (path.isAbsolute(file) || file.split(RegExp(r'[/\\]')).contains('..')) {
      throw const FormatException('媒體路徑無效');
    }
    return LocalMediaItem(
      id: value['id'] as String,
      drama: Drama.fromJson(Map<String, dynamic>.from(value['drama'] as Map)),
      file: file,
      kind: value['kind'] as String,
      episodes: (value['episodes'] as List).map(intValue).toList(),
      duration: (value['duration'] as num).toDouble(),
      bytes: intValue(value['bytes']),
      created: DateTime.parse(value['created'] as String),
      videoTranscodes: intValue(value['videoTranscodes']),
      audioTranscodes: intValue(value['audioTranscodes']),
      jobId: value['jobId'] as String? ?? '',
      sourceVersion: value['sourceVersion'] as String? ?? '',
      decodeVerified: value['decodeVerified'] == true,
      specialNumber: intValue(value['specialNumber']),
      processingSchema: intValue(value['processingSchema']),
    );
  }
}

Future<String?> _resolvedWindowsMediaPath(String directory, String file) async {
  try {
    return await File(path.join(directory, file)).resolveSymbolicLinks();
  } on FileSystemException {
    return null;
  }
}

Future<String> _mediaPathKey(String directory, String file) async {
  final normalized = path.normalize(file);
  if (!Platform.isWindows) return normalized;
  return await _resolvedWindowsMediaPath(directory, normalized) ??
      normalized.toLowerCase();
}

String xmlText(String value) => value
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&apos;');

String embyShowNfo(Drama drama, {bool localPoster = false}) {
  final uri = Uri.tryParse(drama.cover);
  final cover = localPoster
      ? 'poster.jpg'
      : uri != null && {'https', 'http'}.contains(uri.scheme)
      ? drama.cover
      : '';
  return '<?xml version="1.0" encoding="utf-8"?>\n<tvshow>'
      '<title>${xmlText(drama.title)}</title><plot>${xmlText(drama.description)}</plot>'
      '<uniqueid type="zhenguojian" default="true">${xmlText(drama.id)}</uniqueid>'
      '${cover.isEmpty ? '' : '<thumb aspect="poster">${xmlText(cover)}</thumb>'}'
      '<season>1</season><episode>${drama.episodes}</episode></tvshow>\n';
}

String embyEpisodeNfo(DownloadJob job, {int? exportNumber}) =>
    '<?xml version="1.0" encoding="utf-8"?>\n'
    '<episodedetails><title>${xmlText(job.episode.title)}</title>'
    '<showtitle>${xmlText(job.drama.title)}</showtitle><season>1</season><episode>${exportNumber ?? job.episode.number}</episode>'
    '<plot>${xmlText(job.drama.description)}</plot>'
    '<uniqueid type="zhenguojian" default="true">${xmlText(job.id)}</uniqueid></episodedetails>\n';

String _safeName(String name) {
  var result = name
      .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1F]'), '_')
      .trim()
      .replaceAll(RegExp(r'[. ]+$'), '');
  if (result.isEmpty) result = '短劇';
  return String.fromCharCodes(result.runes.take(60));
}

class MediaLibrary extends ChangeNotifier {
  MediaLibrary(
    this.repository,
    this.store, {
    MediaExecutor? executor,
    this.automaticWorker = false,
  }) : executor = executor ?? FFmpegExecutor() {
    _observedEpoch = store.profileEpoch;
    store.addListener(_accessChanged);
    ShutdownCoordinator.current.register(this, 20, close, label: '正在等待媒體合併與匯出');
  }
  final AppRepository repository;
  final LocalStore store;
  final MediaExecutor executor;
  final bool automaticWorker;
  DownloadMP4Worker? _mp4;
  bool get finalizeBusy => _mp4?.busy == true;
  Future<void> finalizeDownloads() async {
    if (_disposed || _suspended) return;
    await (_mp4 ??= DownloadMP4Worker(repository)).run();
  }

  static MediaLibrary? current;
  MergeQueue? _merges;
  MergeQueue get merges => _merges ??= MergeQueue(this);
  int? _taskEpoch;
  late int _observedEpoch;
  Set<String> _taskSources = const {};
  final _showFolders = <String, String>{};
  final _specialNumbers = <String, int>{};

  void _accessChanged() {
    if (_observedEpoch != store.profileEpoch || !store.canDownload) {
      _observedEpoch = store.profileEpoch;
      unawaited(_merges?.pauseUnavailable() ?? Future<void>.value());
      if (busy) unawaited(cancel());
      unawaited(_mp4?.cancel() ?? Future<void>.value());
    }
  }

  bool _disposed = false;
  @override
  void notifyListeners() {
    if (!_disposed) super.notifyListeners();
  }

  Timer? _timer;
  Completer<void>? _taskIdle;
  Future<void>? _closing;
  MediaLibrary? _automatic;
  String? root;
  _MediaIndexSnapshot? _indexSnapshot;
  String indexWarning = '';
  bool get indexReadOnly => _indexSnapshot?.damaged == true;
  bool get canRepairMediaIndex =>
      indexReadOnly && _indexSnapshot?.usable == true;
  List<LocalMediaItem> _items = [];
  final _skipped = <String>{};
  bool busy = false, _checking = false, _cancelled = false, _suspended = false;
  int _cancelGeneration = 0;
  bool get suspended => _suspended;
  set suspended(bool value) {
    _suspended = value;
    _automatic?.suspended = value;
    if (value) {
      unawaited(_mp4?.cancel() ?? Future<void>.value());
      unawaited(_merges?.pauseUnavailable(all: true) ?? Future<void>.value());
    }
  }

  String status = '', error = '';
  double progress = 0;
  DateTime _retryAfter = DateTime(2000);

  static void attach(AppRepository repository, LocalStore store) {
    current?.dispose();
    final library = MediaLibrary(repository, store);
    current = library;
    if (Platform.isAndroid && repository.supportsDownloads) {
      unawaited(() async {
        try {
          final jobs = await repository.downloads();
          if (!library._disposed &&
              (store.autoExport || jobs.any((job) => job.active))) {
            await BackgroundDownloads.ensureStarted();
          }
        } catch (error) {
          library.error = error.toString();
        }
      }());
    }
    if (!Platform.isAndroid) {
      final automatic = MediaLibrary(
        repository is NativeRepository
            ? NativeRepository(background: true)
            : repository,
        store,
        automaticWorker: true,
      );
      library._automatic = automatic;
      library._timer = Timer.periodic(const Duration(seconds: 8), (_) {
        unawaited(
          BackgroundWorkMonitor.forTask('mp4').run(
            automatic.finalizeDownloads,
            cancelled: () => automatic.suspended || automatic._disposed,
          ),
        );
        unawaited(
          BackgroundWorkMonitor.current.run(
            () => BackgroundWorkMonitor.current.step(
              '自動匯出媒體',
              () => automatic.maybeExport(reportFailure: true),
            ),
            cancelled: () => automatic.suspended || automatic._disposed,
          ),
        );
      });
    }
  }

  List<LocalMediaItem> get items =>
      _items
          .where(
            (item) =>
                store.canDownload && store.allowsSource(item.drama.source),
          )
          .toList()
        ..sort((a, b) => b.created.compareTo(a.created));
  String fileFor(LocalMediaItem item) {
    if (root == null) throw AppFailure('媒體目錄尚未就緒');
    final file = path.join(root!, item.file);
    if (!path.isWithin(root!, file)) throw AppFailure('媒體路徑無效');
    return file;
  }

  Future<bool> _hasOtherMediaOwner(LocalMediaItem item) async {
    for (final entry in _items) {
      if (entry.id == item.id || !path.equals(entry.file, item.file)) continue;
      if (!Platform.isWindows ||
          path.normalize(entry.file) == path.normalize(item.file)) {
        return true;
      }
      final left = await _resolvedWindowsMediaPath(root!, item.file);
      final right = await _resolvedWindowsMediaPath(root!, entry.file);
      if (left == null || right == null || left == right) return true;
    }
    return false;
  }

  Future<void> reload({bool duringTask = false}) async {
    if (busy && !duringTask) return;
    if (!duringTask) await repository.workLease('media', 'start');
    try {
      final directory = await repository.downloadDirectory();
      if (directory.isEmpty) throw AppFailure('無法讀取下載位置');
      await _recoverMediaCommits(directory);
      await _reload(duringTask: duringTask);
    } finally {
      if (!duringTask) await repository.workLease('media', 'end');
    }
  }

  Future<void> _reload({bool duringTask = false}) async {
    if (busy && !duringTask) return;
    final directory = await repository.downloadDirectory();
    if (directory.isEmpty) throw AppFailure('無法讀取下載位置');
    final snapshot = await _readMediaIndex(directory);
    _indexSnapshot = snapshot;
    indexWarning = !snapshot.usable
        ? '索引與備份無法讀取；原影片與索引已保留，可重新匯出已下載分集。'
        : snapshot.backup
        ? '目前使用最後有效索引；原索引已保留，請確認後保存救援結果。'
        : snapshot.rejected > 0
        ? '已隔離 ${snapshot.rejected} 筆無效索引資料；正常資料可讀，確認後可保存救援結果。'
        : '';
    var items = <LocalMediaItem>[];
    final skipped = <String>{},
        folders = <String, String>{},
        numbers = <String, int>{};
    {
      final data = snapshot.data;
      items = (data['items'] as List)
          .map(
            (value) => LocalMediaItem.fromJson(
              Map<String, dynamic>.from(value as Map),
            ),
          )
          .toList();
      if (items.map((item) => item.id).toSet().length != items.length) {
        throw AppFailure('本機媒體記錄重複，原始檔案已保留');
      }
      final counts = <String, int>{}, keys = <String, String>{};
      for (final item in items) {
        final key = keys[item.id] = await _mediaPathKey(directory, item.file);
        counts.update(key, (count) => count + 1, ifAbsent: () => 1);
      }
      items = [
        for (final item in items)
          if (!item.merged && counts[keys[item.id]]! > 1)
            LocalMediaItem.fromJson({...item.toJson(), 'sourceVersion': ''})
          else
            item,
      ];
      skipped.addAll((data['skipped'] as List? ?? []).cast<String>());
      for (final entry in (data['showFolders'] as Map? ?? {}).entries) {
        final folder = entry.value as String;
        if (!_validShowFolder(folder)) throw AppFailure('匯出目錄記錄無效，原始檔案已保留');
        folders[entry.key as String] = folder;
      }
      for (final entry in (data['specialNumbers'] as Map? ?? {}).entries) {
        final number = intValue(entry.value);
        if (number < 1 || number > 100000) throw AppFailure('特別篇編號無效，原始檔案已保留');
        numbers[entry.key as String] = number;
      }
      for (final item in items.where((item) => !item.merged)) {
        final folder = path.dirname(path.dirname(item.file));
        if (_validShowFolder(folder)) {
          folders.putIfAbsent(item.drama.id, () => folder);
        }
      }
      if (folders.values.toSet().length != folders.length) {
        throw AppFailure('不同劇集的匯出目錄衝突，原始檔案已保留');
      }
      for (final item in items.where(
        (item) =>
            item.special &&
            item.specialNumber > 0 &&
            item.id.startsWith('special-'),
      )) {
        numbers.putIfAbsent(
          '${item.drama.id}\u0000${item.id.substring(8)}',
          () => item.specialNumber,
        );
      }
      final uniqueNumbers = <String>{};
      for (final entry in numbers.entries) {
        final show = entry.key.split('\u0000').first;
        if (!uniqueNumbers.add('$show\u0000${entry.value}')) {
          throw AppFailure('特別篇編號重複，原始檔案已保留');
        }
      }
    }
    if (busy && !duringTask) return;
    root = directory;
    _items = items;
    _skipped
      ..clear()
      ..addAll(skipped);
    _showFolders
      ..clear()
      ..addAll(folders);
    _specialNumbers
      ..clear()
      ..addAll(numbers);
    notifyListeners();
  }

  Future<void> _writeText(File target, String content) async {
    await target.parent.create(recursive: true);
    final temporary = File('${target.path}.writing');
    await temporary.writeAsString(content, flush: true);
    await temporary.rename(target.path);
  }

  String _mediaContent() {
    final content = jsonEncode({
      'items': _items.map((item) => item.toJson()).toList(),
      'skipped': _skipped.toList(),
      'showFolders': _showFolders,
      'specialNumbers': _specialNumbers,
    });
    if (utf8.encode(content).length > 16 * 1024 * 1024) {
      throw AppFailure('本機媒體記錄已滿，請先整理成品記錄');
    }
    return content;
  }

  Future<void> _save() async {
    await _writeText(
      File(path.join(root!, 'media-library.json')),
      _mediaContent(),
    );
    await _writeText(
      File(path.join(root!, 'media-library.last-good.json')),
      _mediaContent(),
    );
  }

  void _check() {
    if (_disposed ||
        _cancelled ||
        suspended ||
        !store.canDownload ||
        _taskEpoch != null && _taskEpoch != store.profileEpoch ||
        _taskSources.any((source) => !store.allowsSource(source))) {
      throw AppFailure('本機媒體處理已停止，原分集與還原記錄會保留');
    }
  }

  Future<T> _task<T>(
    String name,
    Future<T> Function(Directory temporary) action, {
    String? workspace,
    Set<String> sources = const {},
    bool readOnly = false,
    bool allowDamagedIndex = false,
  }) async {
    if (busy) throw AppFailure('已有本機媒體工作正在處理');
    if (!store.canDownload ||
        sources.any((source) => !store.allowsSource(source))) {
      throw AppFailure('目前使用者沒有媒體處理權限');
    }
    _taskEpoch = store.profileEpoch;
    _taskSources = sources;
    busy = true;
    final idle = _taskIdle = Completer<void>();
    status = name;
    error = '';
    progress = 0;
    _cancelled = false;
    notifyListeners();
    Directory? temporary;
    bool lease = false;
    try {
      if (!automaticWorker) await BackgroundDownloads.ensureStarted();
      await repository.workLease('media', 'start');
      lease = true;
      await reload(duringTask: true);
      if (indexReadOnly && !readOnly && !allowDamagedIndex) {
        throw AppFailure('索引需要救援，請先確認並保存救援索引；原資料已保留');
      }
      if (!readOnly) {
        final sweep = await cleanMediaWorkspace(
          Directory(root!),
          check: _check,
        );
        AppDiagnostics.record(
          'media_workspace_cleaned',
          durationMs: sweep.duration.inMilliseconds,
          metrics: {'scanned': sweep.scanned, 'removed': sweep.removed},
        );
      }
      if (readOnly) {
        temporary = Directory(root!);
      } else if (workspace != null) {
        if (!RegExp(r'^[a-zA-Z0-9_-]{1,100}$').hasMatch(workspace)) {
          throw AppFailure('合併工作編號無效');
        }
        temporary = Directory(path.join(root!, '.merge-work', workspace));
        await temporary.create(recursive: true);
      } else {
        temporary = await Directory(root!).createTemp('.media-work-');
      }
      _check();
      final result = await action(temporary);
      progress = 1;
      status = '處理完成';
      return result;
    } catch (failure) {
      error = failure.toString();
      status = _cancelled ? '已取消' : '處理未完成';
      notifyListeners();
      rethrow;
    } finally {
      await waitForMediaTasks(executor);
      if (!readOnly &&
          workspace == null &&
          temporary != null &&
          await temporary.exists()) {
        try {
          await temporary.delete(recursive: true);
        } catch (_) {}
      }
      if (lease) {
        try {
          await repository.workLease('media', 'end');
        } catch (_) {}
      }
      busy = false;
      idle.complete();
      _taskEpoch = null;
      _taskSources = const {};
      notifyListeners();
    }
  }

  Future<void> cancel() async {
    _cancelGeneration++;
    _cancelled = true;
    await Future.wait([
      executor.cancel(),
      if (_automatic != null) _automatic!.cancel(),
    ]);
  }

  Future<MediaProbe> _prepare(
    DownloadJob job,
    String destination,
    double base,
    double weight,
  ) async {
    _check();
    final plan = await repository.localPlayback(job.drama, job.episode);
    try {
      _check();
      if (plan == null || !plan.local) {
        throw AppFailure('第 ${job.episode.number} 集尚未完整下載');
      }
      status = '讀取第 ${job.episode.number} 集';
      notifyListeners();
      final original = await executor.probe(
        plan.url,
        decryptionKey: plan.decryptionKey,
      );
      _check();
      await executor.run([
        ...mediaInputArguments(plan.url, decryptionKey: plan.decryptionKey),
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
        '-map_metadata',
        '0',
        '-avoid_negative_ts',
        'make_zero',
        destination,
      ]);
      _check();
      final probe = await executor.probe(destination);
      _check();
      verifyMediaDuration(probe, original.duration);
      verifyPreservedMediaMetadata(original, probe);
      progress = base + weight;
      notifyListeners();
      return probe;
    } finally {
      await waitForMediaTasks(executor);
      if (plan != null) await repository.release(plan.session);
    }
  }

  String _sourceVersion(DownloadJob job) =>
      '${job.created}-${job.bytes}-${job.actualQuality}'
      '${job.revision > 0 ? '-${job.revision}' : ''}';

  Future<Map<File, String>> _exportTexts(DownloadJob job, File target) async =>
      {
        File(path.join(target.parent.parent.path, 'tvshow.nfo')):
            await _showMetadataContent(job.drama, target.parent.parent),
        File(path.setExtension(target.path, '.nfo')): embyEpisodeNfo(
          job,
          exportNumber: exportEpisodeNumber(target.path),
        ),
      };

  Future<void> _exportMetadata(DownloadJob job, File target) async {
    await _commitMediaFiles(texts: await _exportTexts(job, target));
  }

  Future<void> exportJobs(
    List<DownloadJob> selected, {
    bool automatic = false,
    bool force = false,
  }) async {
    final jobs = selected.where((job) => job.completed).toList()
      ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
    if (jobs.isEmpty) throw AppFailure('沒有已下載的分集');
    await _task('準備匯出 Emby', (temporary) async {
      for (var i = 0; i < jobs.length; i++) {
        _check();
        final job = jobs[i], id = 'export-${jobs[i].id}';
        if (automatic && _skipped.contains(job.id)) continue;
        final existing = _items.where((item) => item.id == id).firstOrNull;
        final shared = existing != null && await _hasOtherMediaOwner(existing);
        if (!force &&
            !shared &&
            existing?.sourceVersion == _sourceVersion(job) &&
            await File(fileFor(existing!)).exists()) {
          if (!automatic) {
            await _exportMetadata(job, File(fileFor(existing)));
          }
          progress = (i + 1) / jobs.length;
          notifyListeners();
          continue;
        }
        final intermediate = path.join(temporary.path, 'export-$i.mkv');
        final probe = await _prepare(
          job,
          intermediate,
          i / jobs.length,
          .8 / jobs.length,
        );
        _check();
        status = '匯出第 ${job.episode.number} 集';
        notifyListeners();
        final show = await _showDirectory(job.drama);
        final relative = await _episodeExportPath(job, show);
        final target = File(path.join(root!, relative));
        await target.parent.create(recursive: true);
        final texts = await _exportTexts(job, target);
        final previous = List<LocalMediaItem>.of(_items);
        final previousSkipped = Set<String>.of(_skipped);
        _items.removeWhere((item) => item.id == id);
        _items.add(
          LocalMediaItem(
            id: id,
            drama: job.drama,
            file: relative,
            kind: 'export',
            episodes: [job.episode.number],
            duration: probe.duration,
            bytes: await File(intermediate).length(),
            created: DateTime.now(),
            jobId: job.id,
            sourceVersion: _sourceVersion(job),
          ),
        );
        _skipped.remove(job.id);
        try {
          await _commitMediaFiles(
            files: {target: File(intermediate)},
            texts: texts,
          );
        } catch (_) {
          _items = previous;
          _skipped
            ..clear()
            ..addAll(previousSkipped);
          rethrow;
        }
        progress = (i + 1) / jobs.length;
        notifyListeners();
      }
    }, sources: jobs.map((job) => job.drama.source).toSet());
  }

  void retryAutomatic() {
    _retryAfter = DateTime(2000);
    _automatic?._retryAfter = DateTime(2000);
  }

  Future<void> maybeExport({bool reportFailure = false}) async {
    if (_checking ||
        finalizeBusy ||
        busy ||
        suspended ||
        DateTime.now().isBefore(_retryAfter)) {
      return;
    }
    _checking = true;
    final cancellation = _cancelGeneration;
    final epoch = store.profileEpoch;
    try {
      if (automaticWorker) await store.reload();
      if (!store.autoExport) return;
      final jobs = await repository.downloads();
      if (jobs.any((job) => job.state == 'processing') ||
          !jobs.any((job) => job.completed)) {
        return;
      }
      await reload();
      final pending = <DownloadJob>[];
      for (final job in jobs.where(
        (job) => job.completed && !_skipped.contains(job.id),
      )) {
        final item = _items
            .where((item) => item.id == 'export-${job.id}')
            .firstOrNull;
        if (item == null ||
            item.sourceVersion != _sourceVersion(job) ||
            !await File(fileFor(item)).exists()) {
          pending.add(job);
        }
      }
      if (pending.isNotEmpty) await exportJobs(pending, automatic: true);
    } catch (failure) {
      if (_disposed ||
          suspended ||
          cancellation != _cancelGeneration ||
          epoch != store.profileEpoch ||
          !store.canDownload) {
        return;
      }
      if (!reportFailure) {
        _retryAfter = DateTime.now().add(const Duration(minutes: 2));
      }
      error = failure.toString();
      if (reportFailure) rethrow;
    } finally {
      _checking = false;
    }
  }

  Future<void> remove(LocalMediaItem selected) async {
    await _task('刪除本機媒體', (_) async {
      final item = _items.where((item) => item.id == selected.id).firstOrNull;
      if (item == null) return;
      final file = File(fileFor(item));
      final previous = List<LocalMediaItem>.of(_items);
      final previousSkipped = Set<String>.of(_skipped);
      if (!item.merged && item.jobId.isNotEmpty) _skipped.add(item.jobId);
      _items.removeWhere((entry) => entry.id == item.id);
      try {
        final shared = await _hasOtherMediaOwner(item);
        await _commitMediaFiles(
          files: shared
              ? const {}
              : {file: null, File(path.setExtension(file.path, '.nfo')): null},
        );
      } catch (_) {
        _items = previous;
        _skipped
          ..clear()
          ..addAll(previousSkipped);
        rethrow;
      }
    }, sources: {selected.drama.source});
  }

  @override
  void dispose() {
    _disposed = true;
    _cancelled = true;
    _timer?.cancel();
    _merges?.dispose();
    store.removeListener(_accessChanged);
    _automatic?.dispose();
    unawaited(
      close()
          .then((_) => ShutdownCoordinator.current.unregister(this))
          .catchError((Object _) {}),
    );
    super.dispose();
  }

  Future<void> close() =>
      _closing ??= _close().catchError((Object error, StackTrace stack) {
        _closing = null;
        Error.throwWithStackTrace(error, stack);
      });
  Future<void> _close() async {
    _suspended = true;
    _timer?.cancel();
    _merges?._timer?.cancel();
    await cancel();
    await _mp4?.close();
    await _taskIdle?.future;
    await _merges?.close();
    await _automatic?.close();
    if (!Platform.isAndroid && !automaticWorker) {
      await BackgroundWorkMonitor.forTask('mp4').settled;
      await BackgroundWorkMonitor.forTask('mp4').flushed;
      await BackgroundWorkMonitor.current.settled;
      await BackgroundWorkMonitor.current.flushed;
    }
  }
}
