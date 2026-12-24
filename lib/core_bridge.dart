import 'dart:io';
import 'dart:async';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

export 'app_repository.dart';
import 'app_repository.dart';
import 'aggregate_search.dart';
import 'models.dart';
import 'download_repository.dart';
import 'background_downloads.dart';
import 'local_store.dart';
import 'lan_controller.dart';
import 'app_build.dart';
import 'app_layout.dart' show appVersion;
import 'core_build_contract.dart';
import 'source_registry_repair.dart';
import 'source_status.dart';
import 'shared_source_reads.dart';
import 'ranking_models.dart';
import 'cover_decoder.dart';
import 'download_collections.dart';
import 'download_storage.dart';
import 'native_protocol.dart';
import 'native_core_transport.dart';
import 'resource_settings.dart';
import 'app_diagnostics.dart';

class NativeRepository extends AppRepository {
  static final _coverDecoder = CoverDecoder();
  NativeRepository({this.background = false, NativeCoreTransport? transport})
    : _transport = transport ?? NativeCoreTransport();
  final bool background;
  final NativeCoreTransport _transport;
  final _catalogOwner = Object();
  final _detailOwner = Object();
  late final _shared = SharedSourceReads(_readOwner, _transport.request);
  @override
  Future<void> prepareExit() async {
    await _call({'action': NativeAction.prepareExit});
  }

  LocalStore? access;
  static int _ownerSerial = 0;
  final _readOwner =
      "${DateTime.now().microsecondsSinceEpoch}-${_ownerSerial++}";
  int _readSequence = 0;
  final _activeReads = <String, int>{};
  Map<String, SourceSearch>? _sourceSearch;
  Map<String, SourceCapabilities> _sourceCapabilities = const {};

  @override
  SourceCapabilities sourceCapabilities(String source) =>
      _sourceCapabilities[source] ?? super.sourceCapabilities(source);
  Map<String, bool> _sourceCategories = const {};

  @override
  bool supportsCategories(String source) =>
      _sourceCapabilities[source]?.categories ??
      _sourceCategories[source] ??
      true;

  @override
  SourceSearch sourceSearch(String id) =>
      _sourceCapabilities[id]?.search ??
      (_sourceSearch == null
          ? super.sourceSearch(id)
          : _sourceSearch![id] ?? const SourceSearch());

  DateTime? _environmentObservedAt, _environmentDiagnosticAt;
  DateTime? get downloadEnvironmentObservedAt => _environmentObservedAt;

  Future<void> refreshDownloadEnvironment({bool strict = false}) async {
    if (!Platform.isAndroid) return;
    try {
      final value = await const MethodChannel('watcher/download_environment')
          .invokeMapMethod<String, dynamic>('snapshot')
          .timeout(const Duration(seconds: 3));
      if (value == null ||
          value['networkKnown'] is! bool ||
          value['chargingKnown'] is! bool ||
          value['networkKnown'] == true &&
              (value['connected'] is! bool || value['metered'] is! bool) ||
          value['chargingKnown'] == true && value['charging'] is! bool) {
        throw AppFailure(
          '下載條件資料格式無效',
          code: 'invalid_response',
          operation: 'downloadEnvironment',
        );
      }
      try {
        await _call({
          'action': NativeAction.updateDownloadEnvironment,
          'downloadEnvironment': value,
        });
      } on AppFailure catch (error) {
        if (error.code == 'result_uncertain') {
          throw AppFailure(
            '下載條件更新尚未確認，將重新取得條件',
            code: 'environment_unavailable',
            operation: 'updateDownloadEnvironment',
            disposition: FailureDisposition.retry,
            cause: error,
          );
        }
        rethrow;
      }
      _environmentObservedAt = DateTime.now();
      if (value['networkKnown'] != true || value['chargingKnown'] != true) {
        throw AppFailure(
          '部分網路或電源條件尚無法確認，正在等候系統更新',
          code: 'environment_unknown',
          operation: 'downloadEnvironment',
        );
      }
    } catch (error, stack) {
      final failure = error is AppFailure
          ? error
          : AppFailure(
              '無法更新網路與電源條件，將有限次重試',
              code: 'environment_unavailable',
              operation: 'downloadEnvironment',
              cause: error,
              stackTrace: stack,
            );
      if (_environmentDiagnosticAt == null ||
          DateTime.now().difference(_environmentDiagnosticAt!) >=
              const Duration(seconds: 30)) {
        _environmentDiagnosticAt = DateTime.now();
        AppDiagnostics.record(
          'download_environment_failed',
          operation: failure.operation,
          code: failure.code,
          message: {
            'error': failure.toString(),
            'lastObservedAt': _environmentObservedAt?.toUtc().toIso8601String(),
          },
        );
      }
      if (strict) Error.throwWithStackTrace(failure, stack);
    }
  }

  @override
  Future<Map<String, dynamic>> diagnostics() async {
    if (access != null && (access!.locked || !access!.profile.admin)) {
      throw AppFailure('僅管理員可匯出診斷報告');
    }
    return _call({'action': NativeAction.diagnostics});
  }

  @override
  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  ) => _call({'action': NativeAction.lan, 'command': command, 'lan': payload});

  @override
  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    _authorize(drama.source);
    final epoch = access?.profileEpoch;
    final downloaded = await preferredDownloadedPlayback(drama, episode);
    if (epoch != access?.profileEpoch) {
      if (downloaded != null) await release(downloaded.session);
      throw AppFailure('使用者已切換，請重新操作');
    }
    if (downloaded != null) return downloaded;
    final data = await _read('handoff', {
      'action': NativeAction.prepareHandoff,
      'drama': drama.toJson(),
      'chapter': episode.raw,
      'index': episode.number,
      'quality': quality,
      'force': true,
    });
    return PlaybackPlan.fromJson(data);
  }

  @override
  Future<void> cancelHandoff() async {
    await _cancelReads('handoff');
  }

  void _adminPermission() {
    if (access != null && (access!.locked || !access!.profile.admin)) {
      throw AppFailure('僅管理員可修改本機資源設定');
    }
  }

  @override
  Future<ResourceSettings> resourceSettings() async {
    _adminPermission();
    return ResourceSettings.fromJson(
      await _call({'action': NativeAction.resourceSettings}),
    );
  }

  @override
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async {
    _adminPermission();
    return ResourceSettings.fromJson(
      await _call({
        'action': NativeAction.saveResourceSettings,
        'settings': settings.toJson(),
      }),
    );
  }

  Future<Map<String, dynamic>> _read(
    String scope,
    Map<String, dynamic> input,
  ) async {
    final sequence = ++_readSequence;
    _activeReads[scope] = sequence;
    try {
      return await _call({
        ...input,
        'session': '$_readOwner:$scope',
        'sequence': sequence,
      });
    } finally {
      if (_activeReads[scope] == sequence) _activeReads.remove(scope);
    }
  }

  Future<void> _cancelReads(String prefix) async {
    final reads = _activeReads.entries
        .where((entry) => entry.key.startsWith(prefix))
        .toList();
    await Future.wait(
      reads.map((entry) async {
        try {
          await _call({
            'action': NativeAction.cancelRead,
            'session': '$_readOwner:${entry.key}',
            'sequence': entry.value,
          });
        } catch (_) {}
      }),
    );
  }

  @override
  Future<void> cancelPreload() async {
    await _cancelReads('preload');
  }

  @override
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) async {
    if (!online) {
      _authorize(drama.source);
      final epoch = access?.profileEpoch;
      final downloaded = await preferredDownloadedPlayback(drama, episode);
      if (epoch != access?.profileEpoch) {
        if (downloaded != null) await release(downloaded.session);
        throw AppFailure('使用者已切換，請重新操作');
      }
      if (downloaded != null) return downloaded;
    }
    return PlaybackPlan.fromJson(
      await _read('preload', {
        'action': NativeAction.preload,
        'drama': drama.toJson(),
        'chapter': episode.raw,
        'index': episode.number,
        'quality': quality,
        'force': true,
      }),
    );
  }

  @override
  Future<void> cancelCatalog() => cancelCatalogFor(_catalogOwner);
  @override
  Future<void> cancelCatalogFor(Object owner) => _shared.cancel(owner);
  @override
  Future<void> cancelDetailFor(Object owner) => _shared.cancel(owner);
  @override
  Future<void> cancelSuggestions() => _cancelReads('suggestions');
  @override
  Future<void> cancelRecommendations() => _cancelReads('recommendations-');

  @override
  Future<AggregateSearchSummary> aggregateSearch(String query) async {
    final candidates = SourceSite.values
        .where((site) => site.catalogEnabled && sourceSearch(site.id).online)
        .toList();
    final groups = <AggregateSearchGroup>[];
    final failed = <String>[];
    await Future.wait(
      candidates.map((site) async {
        try {
          final page = await catalogFor(
            Object(),
            site.id,
            page: 1,
            query: query,
            category: '',
            force: false,
          );
          var rate = 0.0;
          try {
            rate = (await sourceStatus(site.id)).routeSuccessRate;
          } catch (_) {}
          groups.add(
            AggregateSearchGroup(
              source: site,
              dramas: page.items,
              successRate: rate,
              warning: page.warning,
              degraded: rate > 0 && rate < 30,
            ),
          );
        } catch (_) {
          failed.add(site.id);
        }
      }),
    );
    groups.sort((a, b) {
      final aRank = a.degraded ? 1 : 0;
      final bRank = b.degraded ? 1 : 0;
      if (aRank != bRank) return aRank - bRank;
      return b.successRate.compareTo(a.successRate);
    });
    return AggregateSearchSummary(groups: groups, failedSources: failed);
  }

  @override
  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  }) async {
    _authorize('hongguo');
    return CatalogPage.fromJson(
      await _read('recommendations-$genre', {
        'action': NativeAction.recommendations,
        'category': genre,
        'command': more ? 'more' : '',
        'force': force,
      }),
    );
  }

  @override
  Future<Drama?> supplementMetadata(Drama drama) async {
    if (!(drama.source == 'hongguo' && drama.onlineDate.isEmpty ||
        drama.source == 'huangdou' &&
            (drama.heat.isEmpty || drama.vipStatus == null))) {
      return null;
    }
    final result = await _read('metadata', {
      'action': NativeAction.metadata,
      'drama': drama.toJson(),
    });
    return Drama.fromJson(Map<String, dynamic>.from(result['drama'] as Map));
  }

  @override
  bool get supportsSourceManagement => true;

  @override
  Future<List<RankingBoard>> rankingBoards() async {
    final result = await _call({'action': NativeAction.rankingBoards});
    return [
          for (final row in result['items'] as List? ?? [])
            RankingBoard.fromJson(Map<String, dynamic>.from(row as Map)),
        ]
        .where(
          (board) =>
              SourceSite.isAvailable(board.source) &&
              (access?.allowsSource(board.source) ?? true),
        )
        .toList();
  }

  @override
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async => RankingPage.fromJson(
    await _call({
      'action': NativeAction.rankings,
      'board': board,
      'page': page,
      'force': force,
    }),
  );

  @override
  Future<SourceStatus> sourceStatus(String source) async =>
      SourceStatus.fromJson(
        await _call({'action': NativeAction.sourceStatus, 'source': source}),
      );

  @override
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) async {
    _authorize(source);
    if (drama != null && drama.source != source) throw AppFailure('站源與劇集不相符');
    final epoch = access?.profileEpoch;
    await refreshDownloadEnvironment();
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    return SourceStatus.fromJson(
      await _call({
        'action': NativeAction.sourceJob,
        'source': source,
        'command': operation,
        if (drama != null) 'drama': drama.toJson(),
      }),
    );
  }

  @override
  Future<SourceStatus> cancelSourceJob(String source) async =>
      SourceStatus.fromJson(
        await _call({'action': NativeAction.cancelSourceJob, 'source': source}),
      );

  void _authorize(String source, {bool download = false}) {
    if (!SourceSite.isAvailable(source)) {
      throw AppFailure('目前版本不包含此站源');
    }
    if (access == null) return;
    if (access!.locked ||
        !access!.allowsSource(source) ||
        download && !access!.canDownload) {
      throw AppFailure('目前使用者沒有此操作權限');
    }
  }

  void _downloadPermission() {
    if (access != null && (access!.locked || !access!.canDownload)) {
      throw AppFailure('目前使用者僅支援線上觀看');
    }
  }

  @override
  Future<List<String>> suggestions(String query) async {
    _authorize('hongguo');
    final result = await _read('suggestions', {
      'action': NativeAction.suggestions,
      'query': query,
    });
    return (result['items'] as List? ?? []).whereType<String>().toList();
  }

  @override
  Future<String> downloadDirectory() async {
    _downloadPermission();
    return (await _call({
              'action': NativeAction.downloadDirectory,
            }))['directory']
            as String? ??
        '';
  }

  Future<void>? _storageAccess;
  Future<void> _ensureDownloadAccess() {
    if (background || !DownloadStorage.android) return Future.value();
    return _storageAccess ??= (() async {
      final path = await downloadDirectory();
      await DownloadStorage.ensureAccess(path);
      await _call({
        'action': NativeAction.downloadDirectory,
        'command': 'retryAccess',
      });
    })().whenComplete(() => _storageAccess = null);
  }

  @override
  Future<Map<String, dynamic>> storage() async {
    _downloadPermission();
    await _ensureDownloadAccess();
    return _call({'action': NativeAction.storage});
  }

  @override
  Future<void> moveDownloads(String directory) async {
    _downloadPermission();
    if (access != null && !access!.profile.admin) {
      throw AppFailure('僅管理員可變更下載目錄');
    }
    final epoch = access?.profileEpoch;
    await _ensureDownloadAccess();
    await DownloadStorage.ensureAccess(directory);
    _downloadPermission();
    if (epoch != access?.profileEpoch ||
        access != null && !access!.profile.admin) {
      throw AppFailure('使用者已變更，請重新選擇目錄');
    }
    await refreshDownloadEnvironment();
    await BackgroundDownloads.ensureStarted();
    await _call({
      'action': NativeAction.moveDownloads,
      'directory': directory,
      'directoryExact': true,
    });
  }

  @override
  Future<Map<String, dynamic>> downloadMP4(
    String command, {
    required String id,
    String session = '',
  }) => _call({
    'action': NativeAction.downloadMP4,
    'command': command,
    'jobId': id,
    'session': session,
  });

  @override
  Future<void> failDownloadMP4(
    String id,
    String session,
    String message,
  ) async {
    await _call({
      'action': NativeAction.downloadMP4,
      'command': 'fail',
      'jobId': id,
      'session': session,
      'mp4Error': AppDiagnostics.sanitize(message),
    });
  }

  @override
  Future<Map<String, dynamic>> claimNextDownloadMP4() =>
      downloadMP4('next', id: '');

  @override
  Future<void> reportDownloadMP4Progress(
    String id,
    String session,
    double progress, {
    String phase = '封裝',
  }) async {
    await _call({
      'action': NativeAction.downloadMP4,
      'command': 'progress',
      'jobId': id,
      'session': session,
      'phase': phase,
      'progress': progress.clamp(0, 1),
    });
  }

  @override
  Future<int> workLease(String id, String command) async => intValue(
    (await _call({
      'action': NativeAction.workLease,
      'jobId': id,
      'command': command,
    }))['count'],
  );
  int _playbackSequence = DateTime.now().microsecondsSinceEpoch;

  Future<Map<String, dynamic>> _call(
    Map<String, dynamic> input, {
    Object? reader,
  }) async {
    try {
      final action = input['action'] as String;
      final unrestricted =
          NativeAction.unrestrictedActions.contains(action) ||
          (NativeAction.unrestrictedCommands[action]?.contains(
                input['command'],
              ) ??
              false);
      final epoch = access?.profileEpoch;
      if (!unrestricted && access?.locked == true) {
        throw AppFailure('請先解鎖目前使用者');
      }
      if (NativeAction.boardActions.contains(action)) {
        _authorize(RankingBoard.sourceForID(input['board'] as String));
      } else if (NativeAction.hongguoActions.contains(action)) {
        _authorize('hongguo');
      } else if (NativeAction.sourceActions.contains(action)) {
        _authorize(input['source'] as String);
      } else if (NativeAction.dramaActions.contains(action)) {
        _authorize(
          (input['drama'] as Map)['source'] as String,
          download: NativeAction.downloadDramaActions.contains(action),
        );
      }
      if (!unrestricted && NativeAction.downloadsActions.contains(action)) {
        _downloadPermission();
      }
      if (action == NativeAction.resolve &&
          access != null &&
          !access!.canDownload) {
        input['force'] = true;
      }
      final profile = access;
      final data = reader == null
          ? await _transport.request(input)
          : await _shared.request(input, reader, profile, epoch);
      if (reader != null &&
          (!identical(profile, access) || access?.locked == true)) {
        throw AppFailure('使用者已切換，請重新操作');
      }
      if (!unrestricted && epoch != access?.profileEpoch) {
        if (data['session'] is String) {
          await release(data['session'] as String);
        }
        if (action == NativeAction.workLease && input['command'] == 'start') {
          await workLease(input['jobId'] as String, 'end');
        }
        throw AppFailure('使用者已切換，請重新操作');
      }
      return data;
    } on AppFailure {
      rethrow;
    } on FormatException catch (error, stackTrace) {
      throw AppFailure(
        '本機核心回傳的資料格式無效',
        code: 'invalid_response',
        cause: error,
        stackTrace: stackTrace,
      );
    } on TypeError catch (error, stackTrace) {
      throw AppFailure(
        '本機核心回傳的資料欄位無效',
        code: 'invalid_response',
        cause: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      throw AppFailure(
        '本機核心載入失敗，請使用完整安裝套件重新安裝',
        code: 'native_core_error',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  @override
  Future<void> initialize() async {
    final directory = await getApplicationSupportDirectory();
    if (!background) AppDiagnostics.enableShutdownLog(directory.path);
    final build = await _call({
      'action': NativeAction.initialize,
      'directory': directory.path,
    });
    const CoreBuildContract(
      version: appVersion,
      identity: coreBuildIdentity,
      registry: sourceRegistryFingerprint,
      allSources: allSourcesEnabled,
    ).validate(build);
    final repaired = build['registryRepaired'];
    SourceRegistryRepair.publish(
      repaired is List
          ? [
              for (final item in repaired)
                if (item is String) item,
            ]
          : const [],
    );
    final sourceCapabilities = build['sourceCapabilities'];
    if (sourceCapabilities is Map) {
      _sourceCapabilities = {
        for (final entry in sourceCapabilities.entries)
          if (entry.key is String && entry.value is Map)
            entry.key as String: SourceCapabilities.fromJson(
              entry.value as Map,
            ),
      };
    }
    final capabilities = build['sourceSearch'];
    final categories = build['sourceCategories'];
    if (categories is Map) {
      _sourceCategories = {
        for (final entry in categories.entries)
          if (entry.key is String && entry.value is bool)
            entry.key as String: entry.value as bool,
      };
    }
    if (capabilities is Map) {
      _sourceSearch = {
        for (final entry in capabilities.entries)
          if (entry.key is String && entry.value is Map)
            entry.key as String: SourceSearch.fromJson(entry.value as Map),
      };
    }
    await refreshDownloadEnvironment();
    if (!background && DownloadStorage.android) {
      try {
        await _ensureDownloadAccess();
      } catch (error) {
        AppDiagnostics.record('download_directory_access', message: error);
      }
    }
    if (!background) await BackgroundDownloads.prepare();
    if (!background) {
      SystemProxyMonitor.start((value) async {
        await _call({
          'action': NativeAction.updateSystemProxy,
          'systemProxy': value,
        });
        await refreshDownloadEnvironment();
      });
    }
  }

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async {
    final result = await _read('categories-$source', {
      'action': NativeAction.categories,
      'source': source,
      'force': force,
    });
    return [
      for (final row in result['items'] as List? ?? const [])
        CatalogCategory.fromJson(Map<String, dynamic>.from(row as Map)),
    ];
  }

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) => catalogFor(
    _catalogOwner,
    source,
    page: page,
    query: query,
    category: category,
    force: force,
  );
  @override
  Future<CatalogPage> catalogFor(
    Object owner,
    String source, {
    required int page,
    required String query,
    required String category,
    required bool force,
  }) async => CatalogPage.fromJson(
    await _call({
      'action': NativeAction.catalog,
      'source': source,
      'page': page,
      'query': query,
      'category': category,
      'force': force,
    }, reader: owner),
  );
  @override
  Future<CatalogPage> cached(String source, {String category = ''}) async =>
      CatalogPage.fromJson(
        await _call({
          'action': NativeAction.cached,
          'source': source,
          'category': category,
        }),
      );
  @override
  Future<List<Drama>> catalogPreview(
    String source, {
    required String category,
  }) => previewFor(_catalogOwner, source, category: category);
  @override
  Future<List<Drama>> previewFor(
    Object owner,
    String source, {
    required String category,
  }) async {
    final ticket = _shared.preview(owner, source, category);
    if (ticket == null) return const [];
    final page = CatalogPage.fromJson(
      await _call({
        'action': NativeAction.cached,
        'command': 'movieProgress',
        'source': source,
        'category': category,
        'session': ticket.session,
        'sequence': ticket.sequence,
      }),
    );
    return _shared.preview(owner, source, category) == ticket
        ? page.items
        : const [];
  }

  @override
  Future<String> cover(Drama drama, {bool force = false}) async {
    final epoch = access?.profileEpoch;
    final result = await _call({
      'action': NativeAction.cover,
      'drama': drama.toJson(),
      'force': force,
    });
    final file = result['path'] as String? ?? '';
    if (file.isEmpty) throw AppFailure('海報暫時無法使用');
    if (result['heic'] != true) return file;
    final converted = await _coverDecoder.convert(
      file,
      () =>
          _call({'action': NativeAction.prepareCover, 'drama': drama.toJson()}),
      force: force,
    );
    _authorize(drama.source);
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    return converted;
  }

  @override
  Future<DramaDetail> detail(Drama drama) => detailFor(_detailOwner, drama);
  @override
  Future<DramaDetail> detailFor(Object owner, Drama drama) async =>
      DramaDetail.fromJson(
        await _call({
          'action': NativeAction.detail,
          'drama': drama.toJson(),
        }, reader: owner),
      );
  @override
  bool get canUseDownloadedPlayback => access?.canDownload ?? true;

  @override
  Future<PlaybackPlan?> downloadedPlayback(Drama drama, Episode episode) async {
    _authorize(drama.source);
    final epoch = access?.profileEpoch;
    final lan = background ? null : LanController.current;
    final plan = identical(lan?.repository, this)
        ? await lan?.downloadedPlayback(drama, episode)
        : null;
    if (epoch != access?.profileEpoch) {
      if (plan != null) await release(plan.session);
      throw AppFailure('使用者已切換，請重新操作');
    }
    return plan;
  }

  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    _authorize(drama.source);
    final epoch = access?.profileEpoch;
    final downloaded = await preferredDownloadedPlayback(drama, episode);
    if (epoch != access?.profileEpoch) {
      if (downloaded != null) await release(downloaded.session);
      throw AppFailure('使用者已切換，請重新操作');
    }
    if (downloaded != null) return downloaded;
    return resolveOnline(drama, episode, quality: quality);
  }

  @override
  Future<PlaybackPlan> recoverPlayback(
    PlaybackPlan failed,
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    if (failed.origin != PlaybackOrigin.lan) {
      return resolve(drama, episode, quality: quality);
    }
    _authorize(drama.source);
    final epoch = access?.profileEpoch;
    final lan = LanController.current;
    if (identical(lan?.repository, this)) {
      lan?.avoidDownloadedPlayback(failed.peerID, drama, episode);
    }
    if (access?.canDownload != false) {
      try {
        final local = await localPlayback(drama, episode);
        if (epoch != access?.profileEpoch) {
          if (local != null) await release(local.session);
          throw AppFailure('使用者已切換，請重新操作');
        }
        if (local?.local == true) return local!;
      } on AppFailure {
        _authorize(drama.source);
      }
    }
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    return resolveOnline(drama, episode, quality: quality);
  }

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async =>
      PlaybackPlan.fromJson(
        await _call({
          'action': NativeAction.fallback,
          'session': current.session,
          'sequence': ++_playbackSequence,
        }),
      );
  @override
  Future<void> cancelPlayback() async {
    final lan = LanController.current;
    if (identical(lan?.repository, this)) {
      lan?.cancelDownloadedPlaybackLookups();
    }
    await _call({
      'action': NativeAction.cancelPlayback,
      'sequence': ++_playbackSequence,
    });
  }

  @override
  bool get supportsDownloads => access?.canDownload ?? true;

  String _downloadSaveWarning = '';
  bool _downloadSavePending = false;
  bool _downloadIndexRescue = false;

  @override
  bool get canRepairDownloadIndex =>
      _downloadIndexRescue &&
      (access == null || !access!.locked && access!.profile.admin);

  @override
  Future<void> repairDownloadIndex() async {
    if (!canRepairDownloadIndex) throw AppFailure('僅管理員可保存下載救援索引');
    await _call({
      'action': NativeAction.downloadDirectory,
      'command': 'repairIndex',
    });
    _downloadIndexRescue = false;
  }

  @override
  String get downloadSaveWarning => _downloadSaveWarning;
  @override
  bool get downloadSavePending => _downloadSavePending;

  @override
  Future<Map<String, dynamic>> downloadTransfer(
    String command, {
    String id = '',
    DownloadJob? job,
    Map<String, dynamic> transfer = const {},
  }) async {
    _downloadPermission();
    if (job != null) _authorize(job.drama.source, download: true);
    if (command == 'begin') {
      await _ensureDownloadAccess();
      await BackgroundDownloads.ensureStarted();
    }
    return _call({
      'action': NativeAction.downloadTransfer,
      'command': command,
      'jobId': id,
      if (job != null) ...{
        'drama': job.drama.toJson(),
        'chapter': job.episode.raw,
        'index': job.episode.number,
        'quality': job.actualQuality,
      },
      'transfer': transfer,
    });
  }

  @override
  Future<List<DownloadJob>> downloads() async {
    final result = await _call({'action': NativeAction.downloads});
    _downloadSaveWarning = result['warning'] as String? ?? '';
    _downloadSavePending = result['saving'] == true;
    _downloadIndexRescue = result['indexRescue'] == true;
    return (result['jobs'] as List? ?? [])
        .whereType<Map>()
        .map((value) => DownloadJob.fromJson(Map<String, dynamic>.from(value)))
        .where(
          (job) =>
              SourceSite.isAvailable(job.drama.source) &&
              (access == null || access!.allowsSource(job.drama.source)),
        )
        .toList();
  }

  @override
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    _authorize(detail.drama.source, download: true);
    if (!sourceCapabilities(detail.drama.source).downloads) {
      throw AppFailure('此站源不支援下載');
    }
    final epoch = access?.profileEpoch;
    await _ensureDownloadAccess();
    await refreshDownloadEnvironment();
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    final result = await _call({
      'action': NativeAction.enqueueDownloads,
      'drama': detail.drama.toJson(),
      'quality': quality,
      'entries': episodes
          .map((episode) => {'chapter': episode.raw, 'index': episode.number})
          .toList(),
    });
    return intValue(result['added']);
  }

  @override
  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async {
    _authorize(detail.drama.source, download: true);
    if (!sourceCapabilities(detail.drama.source).downloads) {
      throw AppFailure('此站源不支援下載');
    }
    final epoch = access?.profileEpoch;
    await _ensureDownloadAccess();
    await refreshDownloadEnvironment();
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    final result = await _call({
      'action': NativeAction.enqueueDownloads,
      'force': true,
      'drama': detail.drama.toJson(),
      'quality': quality,
      'entries': episodes
          .map((episode) => {'chapter': episode.raw, 'index': episode.number})
          .toList(),
    });
    return intValue(result['added']);
  }

  @override
  Future<BatchSearchDownloadSummary> batchSearchDownload(
    String source,
    String query, {
    int quality = 0,
    bool force = false,
  }) async {
    _authorize(source, download: true);
    final capabilities = sourceCapabilities(source);
    if (!capabilities.downloads) {
      throw AppFailure('此站源不支援下載');
    }
    if (!capabilities.search.online) {
      throw AppFailure('此站源不支援在線搜索');
    }
    final epoch = access?.profileEpoch;
    await _ensureDownloadAccess();
    await refreshDownloadEnvironment();
    await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    final result = await _call({
      'action': NativeAction.batchSearchDownload,
      'source': source,
      'query': query,
      'quality': quality,
      'force': force,
    });
    return BatchSearchDownloadSummary(
      added: intValue(result['added']),
      dramas: intValue(result['dramas']),
      failed:
          (result['failed'] as List?)?.map((item) => '').toList() ??
          const <String>[],
      warnings:
          (result['warnings'] as List?)?.map((item) => '').toList() ??
          const <String>[],
    );
  }

  @override
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  }) async {
    _downloadPermission();
    final epoch = access?.profileEpoch;
    if (ids.isEmpty || ids.length > 500) throw AppFailure('每批請選擇 1 至 500 個工作');
    final visible = (await downloads()).map((job) => job.id).toSet();
    if (ids.any((id) => !visible.contains(id))) {
      throw AppFailure('部分工作已刪除或目前使用者無權操作，請重新整理');
    }
    if (command == 'resume') await BackgroundDownloads.ensureStarted();
    if (epoch != access?.profileEpoch) throw AppFailure('使用者已切換，請重新操作');
    return DownloadBatchResult.fromJson(
      await _call({
        'action': NativeAction.controlDownloadBatch,
        'command': command,
        'jobIds': ids,
        if (expectedVersions.isNotEmpty) 'expectedVersions': expectedVersions,
      }),
    );
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    _downloadPermission();
    if (command == 'resume' || command == 'resumeAll') {
      await _ensureDownloadAccess();
      await refreshDownloadEnvironment();
      await BackgroundDownloads.ensureStarted();
    }
    if (access != null && !access!.profile.admin) {
      final visible = await downloads();
      if (command == 'pauseAll' || command == 'resumeAll') {
        for (final job in visible.where(
          (job) => command == 'pauseAll' ? job.active : job.resumable,
        )) {
          await _call({
            'action': NativeAction.controlDownloads,
            'command': command == 'pauseAll' ? 'pause' : 'resume',
            'jobId': job.id,
          });
        }
        return;
      }
      if (!visible.any((job) => job.id == id)) {
        throw AppFailure('目前使用者沒有此下載工作的權限');
      }
    }
    await _call({
      'action': NativeAction.controlDownloads,
      'command': command,
      'jobId': id,
    });
  }

  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async {
    final result = await _call({
      'action': NativeAction.localPlayback,
      'drama': drama.toJson(),
      'chapter': episode.raw,
      'index': episode.number,
    });
    if ((result['url'] as String? ?? '').isEmpty) return null;
    return PlaybackPlan.fromJson(result);
  }

  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async {
    return PlaybackPlan.fromJson(
      await _call({
        'action': NativeAction.resolve,
        'drama': drama.toJson(),
        'chapter': episode.raw,
        'index': episode.number,
        'quality': quality,
        'force': true,
        'sequence': ++_playbackSequence,
      }),
    );
  }

  @override
  Future<void> release(String session) async {
    if (session.startsWith('lan-media:')) {
      final lan = LanController.current;
      if (identical(lan?.repository, this)) {
        await lan?.releaseDownloadedPlayback(session);
      }
      return;
    }
    if (session.isEmpty) {
      return;
    }
    try {
      await _call({'action': NativeAction.release, 'session': session});
    } catch (_) {}
  }
}
