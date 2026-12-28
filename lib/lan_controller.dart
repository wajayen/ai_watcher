import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'movie_stream.dart';
import 'package:nsd/nsd.dart' as nsd;

import 'core_bridge.dart';
import 'lan_models.dart';
import 'lan_sync_models.dart';
import 'local_store.dart';
import 'models.dart';
import 'episode_order.dart';
import 'app_diagnostics.dart';
import 'app_shutdown.dart';
import 'lan_connection_health.dart';
import 'lan_background.dart';
import 'lan_network_policy.dart';
import 'lan_playback_leases.dart';
import 'lan_season_transfer.dart';
import 'lan_season_journal.dart';
import 'lan_lookup_deadline.dart';
import 'lan_request_registry.dart';
import 'lan_retry_policy.dart';

export 'lan_models.dart';
export 'lan_season_transfer.dart';
export 'lan_sync_models.dart';

part 'lan_sync.dart';
part 'lan_playback.dart';
part 'lan_downloads.dart';
part 'lan_file_transfer.dart';
part 'lan_season_catalog.dart';
part 'lan_download_catalog.dart';
part 'lan_network.dart';

class LanController extends ChangeNotifier with WidgetsBindingObserver {
  LanController(
    this.repository,
    this.store, {
    required this.kind,
    LanRetryPolicy? retryPolicy,
  }) : retryPolicy = retryPolicy ?? LanRetryPolicy() {
    store.addListener(_storeChanged);
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 5), (_) => _tick());
    _storeChanged();
  }

  final Set<LanLookupDeadline> _downloadLookups = {};
  Duration get downloadLookupBudget => const Duration(seconds: 6);
  static LanController? current;
  static const serviceType = '_zgj-link._tcp';
  final LanRetryPolicy retryPolicy;
  final AppRepository repository;
  final LocalStore store;
  final String kind;
  bool _disposed = false;
  final _networkObservation = LanNetworkObservation();
  final _discoverySchedule = LanDiscoverySchedule();
  final _pendingScanStops = <nsd.Discovery>{};
  bool _networkChecking = false,
      _recoveringLocal = false,
      _startingLocal = false;
  bool _foregroundStartPending = false;
  bool _foregroundStartDenied = false;
  bool _foregroundActive = false;
  bool _announcementPending = false,
      _resourceWarning = false,
      _scanStopWarning = false,
      _networkWarning = false;
  bool _networkMediaActive = false;
  String _resourceMode = '';
  Duration _streamingUntil = Duration.zero, _localRetryAt = Duration.zero;
  DateTime _announcementRetry = DateTime(2000);
  int _announcementAttempts = 0;
  Duration? _lastResourceReport;
  Map<String, dynamic> _resourceSnapshot = {};
  Future<void>? _rescanWork;
  Future<nsd.Registration>? _pendingAnnouncement;

  bool _fileTransferActive = false;
  Object? _fileTransferBatchOwner;
  int _run = 0;
  String _configuration = '';
  String _generation = '';
  String _selected = '';
  int _revision = -1;
  int _urgentRevision = -1;
  int _sessionEpoch = -1;
  int _syncTicket = 0;
  int _pushSequence = 0;
  bool _connecting = false;
  Object? _pairing;
  bool _pinging = false;
  final _health = LanConnectionHealth();
  String? _heartbeatWarning;
  Future<void>? _disconnecting;
  int _alternateAddress = 0;
  void _healthy() {
    _health.healthy();
    if (error == _heartbeatWarning) error = null;
    _heartbeatWarning = null;
  }

  bool _manual = false;
  bool _syncing = false;
  bool _librarySyncing = false;
  bool _pushing = false;
  DateTime _scanStarted = DateTime.now();
  DateTime _retryAt = DateTime(2000);
  DateTime _lastAutomatic = DateTime(2000);
  Future<void> _lifecycle = Future.value();
  Future<void>? _syncWork;
  Future<void> _inboundWrites = Future.value();
  Timer? _timer;
  Timer? _gather;
  Timer? _urgent;
  nsd.Discovery? _discovery;
  nsd.Registration? _registration;
  final Map<String, LanPeer> _manualPeers = {};
  final Map<String, _LanDownloadShare> _downloadShares = {};
  _LanCatalogSnapshot? _catalogSnapshot, _seasonCatalogSnapshot;
  final _pendingDownloadReleases = <_LanDownloadShare>{};
  Timer? _downloadReleaseRetry;
  int _downloadReleaseAttempts = 0;
  late final _remoteLeases = LanPlaybackLeases<LanConnection>(
    isCurrent: (remote) => receiving && connection == remote,
    renewRemote: (token, remote) async {
      await _request('media/renew', {'token': token}, timeoutMs: 2000);
    },
    closeLocal: (token) async {
      if (receiving) await _native('mediaClose', {'token': token});
    },
    releaseRemote: (token, remote) async {
      await _request('media/release', {
        'token': token,
      }, timeoutMs: 2000).timeout(const Duration(seconds: 3));
    },
    onExternalFailure: (error) =>
        AppDiagnostics.record('lan_lease_remote_failed', message: error),
  );
  final Map<String, DateTime> _downloadAvoidUntil = {};
  Timer? _downloadShareExpiry;
  _LanTransferGate _downloadGate = _LanTransferGate();
  HttpServer? _downloadServer;
  Future<HttpServer>? _downloadServerStarting;
  List<LanPeer> _peers = [];
  late final _requests = LanRequestRegistry(
    (id) async {
      if (receiving) await _native('cancel', {'requestId': id});
    },
    onFailure: (error) =>
        AppDiagnostics.record('lan_request_cancel_failed', message: error),
  );
  _LanIncomingSync? _incomingSync;
  _LanPreparedPlayback? _preparedPlayback;
  final Map<String, Map<String, dynamic>> _playReceipts = {};
  final Set<String> _catalogPeers = {};
  final Map<String, LanPeerCatalogPreview> _peerCatalogs = {};
  LanPeer? local;
  LanConnection? connection;
  LanPlaybackHost? playbackHost;
  Future<void> Function(LanIncomingPlayback)? openPlayback;
  String? error;
  String discoveryMessage = '';
  String syncMessage = '尚未同步';
  String pushMessage = '';
  DateTime? lastSync;
  LanChangeCount? lastLocalCount;
  LanChangeCount? lastRemoteCount;
  int skipped = 0;

  Map<String, dynamic> get _checkedSettings {
    final raw = Map<String, dynamic>.from(store.lanSettings);
    var repaired = false;
    if (!raw.containsKey('enabled')) {
      raw['enabled'] = true;
      repaired = true;
    }
    for (final key in ['enabled', 'autoSync']) {
      if (raw.containsKey(key) && raw[key] is! bool) {
        raw[key] = true;
        repaired = true;
      }
    }
    if (raw.containsKey('name')) lanText(raw['name'], 60);
    final pins = lanMap(raw['pins'] ?? {});
    final validPins = <String, String>{};
    for (final entry in pins.entries) {
      if (RegExp(r'^[a-f0-9]{32}$').hasMatch(entry.key) &&
          entry.value is String &&
          RegExp(r'^[a-f0-9]{64}$').hasMatch(entry.value as String)) {
        validPins[entry.key] = entry.value as String;
      }
    }
    if (validPins.length != pins.length) repaired = true;
    raw['pins'] = validPins.length > 64
        ? Map.fromEntries(validPins.entries.take(64))
        : validPins;
    if (raw['preferred'] != null) {
      final peer = LanPeer.fromJson(lanMap(raw['preferred']));
      if (validPins[peer.id] != peer.pin ||
          raw['remoteAccount'] is! String ||
          !RegExp(r'^[a-f0-9]{32}$').hasMatch(raw['remoteAccount'] as String)) {
        raw.remove('preferred');
        repaired = true;
      }
    }
    if (repaired) AppDiagnostics.record('lan_settings_repaired');
    return raw;
  }

  Map<String, dynamic> get settings {
    try {
      return _checkedSettings;
    } catch (_) {
      error = '裝置互聯設定損毀，已停止互聯；請從原備份還原設定';
      return {};
    }
  }

  bool get enabled => !store.locked && settings['enabled'] == true;

  /// Android 12+ 禁止從背景啟動前景服務，改由恢復前景時補啟動。
  bool get deferForegroundServiceStart =>
      Platform.isAndroid &&
      WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed;
  bool get autoSync => !store.locked && settings['autoSync'] != false;
  bool get receiving =>
      _generation.isNotEmpty &&
      !store.locked &&
      store.profileEpoch == _sessionEpoch;
  bool get connecting => _connecting;
  bool get syncing => _syncing || _incomingSync != null;
  bool get pushing => _pushing;
  bool get manual => _manual;
  String get deviceName {
    final name = settings['name'];
    if (name is String && name.trim().isNotEmpty) return name;
    return switch (kind) {
      'tv' => '電視',
      'computer' => '電腦',
      _ => Platform.isIOS ? 'iPhone' : 'Android 手机',
    };
  }

  int get conflictCount => store.locked
      ? 0
      : store.lanDocument.records.values
            .where((record) => store.allowsSource(record.drama.source))
            .fold(0, (count, record) => count + record.conflicts);
  List<LanPeer> get peers => List.unmodifiable(_peers);
  Set<String> get catalogPeerIds => Set.unmodifiable(_catalogPeers);
  LanPeerCatalogPreview? peerCatalog(LanPeer peer) => _peerCatalogs[peer.id];

  void toggleCatalogPeer(LanPeer peer) {
    if (_catalogPeers.contains(peer.id)) {
      _catalogPeers.remove(peer.id);
    } else if (_catalogPeers.length >= 4) {
      throw StateError('同時預譓上限 4 個裝置，請先取消其中一個');
    } else {
      _catalogPeers.add(peer.id);
    }
    _notify();
  }

  Future<void> refreshPeerCatalogs() async {
    if (_disposed || !receiving || _catalogPeers.isEmpty) return;
    final targets = _peers
        .where((peer) => _catalogPeers.contains(peer.id))
        .toList();
    if (targets.isEmpty) return;
    await Future.wait(
      targets.map((peer) async {
        try {
          _peerCatalogs[peer.id] = await _peerCatalog(peer);
        } catch (error) {
          _peerCatalogs[peer.id] = LanPeerCatalogPreview.failed(
            error.toString(),
          );
        }
      }),
    );
    _notify();
  }

  Future<LanPeerCatalogPreview> _peerCatalog(LanPeer peer) async {
    final current = connection;
    final shared =
        current != null &&
        current.peer.id == peer.id &&
        current.peer.pin == peer.pin;
    final token = shared
        ? current.token
        : lanText(
            (await _native('allow', {
              'deviceId': peer.id,
              'pin': peer.pin,
            }))['token'],
            64,
          );
    final addresses = retryPolicy.candidates(
      peer.id,
      peer.addresses,
      automatic: true,
    );
    final candidates = addresses.isEmpty ? [''] : addresses;
    Object? lastError;
    for (final address in candidates) {
      try {
        if (!shared) {
          final grant = await _native('allow', {
            'deviceId': peer.id,
            'pin': peer.pin,
          });
          await _native('request', {
            'deviceId': peer.id,
            'pin': peer.pin,
            'address': address,
            'path': 'pair',
            'timeoutMs': 8000,
            'requestId': lanID(),
            'payload': {
              ...local!.toJson(),
              ..._peerConfig(),
              'returnToken': grant['token'],
            },
          });
        }
        final data = await _native('request', {
          'deviceId': peer.id,
          'pin': peer.pin,
          'address': address,
          'token': token,
          'path': 'media/catalog',
          'timeoutMs': 8000,
          'requestId': lanID(),
          'payload': {'after': ''},
        });
        final rows = data['items'];
        if (rows is! List || rows.length > 60) {
          throw const FormatException('裝置目錄列表無效');
        }
        final titles = rows
            .take(6)
            .map((row) => lanMap(row)['title'])
            .whereType<String>()
            .where((title) => title.isNotEmpty)
            .toList();
        return LanPeerCatalogPreview(
          ok: true,
          total: rows.length,
          titles: titles,
        );
      } catch (error) {
        lastError = error;
      }
    }
    throw lastError ?? StateError('無法取得裝置目錄');
  }

  String get connectionLabel => connection != null
      ? '已連線 · ${connection!.peer.name}'
      : _connecting
      ? '正在連線'
      : receiving
      ? _peers.length > 1
            ? '請選擇裝置'
            : '正在尋找裝置'
      : enabled
      ? '正在啟動裝置互聯'
      : '裝置互聯已關閉';

  LanPeer? get remembered {
    final value = settings['preferred'];
    if (value == null) return null;
    return LanPeer.fromJson(lanMap(value));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _checkUser(int epoch) {
    if (_disposed || store.locked || store.profileEpoch != epoch) {
      throw StateError('目前使用者已變更，請重新操作');
    }
  }

  Future<Map<String, dynamic>> _native(
    String command, [
    Map<String, dynamic> data = const {},
  ]) => repository.lan(command, {'generation': _generation, ...data});

  List<String> _lanSourceIds() {
    final seen = <String>{};
    final ids = <String>[];
    for (final source in store.sources) {
      if (ids.length >= 128) break;
      if (seen.add(source.id)) ids.add(source.id);
    }
    return ids;
  }

  Map<String, dynamic> _config() => {
    'name': deviceName,
    'kind': kind,
    'account': store.lanDocument.replica,
    'user': store.profile.name,
    'sources': _lanSourceIds(),
    'autoSync': autoSync,
  };

  Map<String, dynamic> _peerConfig() => {
    ..._config(),
    'visibleSources': store.visibleSourceIDs.toList(),
    'mediaCatalog': 3,
    'mediaTransport': 2,
    'fileTransfer': 2,
    'sources': store.sources
        .map((source) => source.id)
        .where(lanLegacySources.contains)
        .toList(),
    'sourceOptions': store.sources.map((source) => source.id).toList(),
  };

  void _storeChanged() {
    if (_disposed) return;
    try {
      final configuration = lanJSON([
        store.profileEpoch,
        store.locked,
        enabled,
        store.locked ? '' : deviceName,
        store.sources.map((source) => source.id).toList(),
      ]);
      if (configuration != _configuration) {
        final expired = _generation;
        if (expired.isNotEmpty) {
          unawaited(
            repository
                .lan('stop', {'generation': expired})
                .catchError((Object _) => <String, dynamic>{}),
          );
        }
        _configuration = configuration;
        retryPolicy.clear();
        cancelDownloadedPlaybackLookups();
        _run++;
        final scheduledRun = _run;
        _syncTicket++;
        _lifecycle = _lifecycle.catchError((Object _) {}).then((_) async {
          if (!_disposed && scheduledRun == _run) await _reconcile();
        });
        unawaited(
          _lifecycle.catchError((Object failure) {
            error = failure.toString();
            _notify();
          }),
        );
        _notify();
        return;
      }
      if (_revision != store.lanRevision) {
        _revision = store.lanRevision;
        if (_urgentRevision != store.lanUrgentRevision) {
          _urgentRevision = store.lanUrgentRevision;
          _urgent?.cancel();
          _urgent = Timer(const Duration(milliseconds: 700), () => flush());
        }
      }
    } catch (failure) {
      error = failure.toString();
      _notify();
    }
  }

  Future<void> setEnabled(bool value) async {
    final values = _checkedSettings;
    await store.saveLanSettings({...values, 'enabled': value});
    await _lifecycle;
  }

  Future<void> setAutoSync(bool value) async {
    final epoch = store.profileEpoch;
    await cancelSync();
    _checkUser(epoch);
    await store.saveLanSettings({..._checkedSettings, 'autoSync': value});
    _checkUser(epoch);
    if (receiving) await _native('configure', {'config': _config()});
    _notify();
    if (value) flush();
  }

  Future<void> rename(String name) async {
    name = name.trim();
    if (name.isEmpty || name.length > 60) throw StateError('裝置名稱需為 1–60 個字');
    await store.saveLanSettings({..._checkedSettings, 'name': name});
    await _lifecycle;
  }

  Future<void> ensureEnabled() async {
    final epoch = store.profileEpoch;
    _checkUser(epoch);
    if (!enabled) await setEnabled(true);
    await _lifecycle;
    _checkUser(epoch);
    if (!receiving) {
      await _reconcile();
    }
    if (!receiving) throw StateError(error ?? '區網服務尚未啟動，請重試');
  }

  String _stoppingGeneration = '';
  Future<void> _stop() async {
    _pushSequence++;
    _pushing = false;
    _pairing = null;
    if (store.locked || store.profileEpoch != _sessionEpoch) {
      lastSync = null;
      lastLocalCount = null;
      lastRemoteCount = null;
      skipped = 0;
      syncMessage = '尚未同步';
      pushMessage = '';
      playbackHost = null;
    }
    if (_generation.isNotEmpty) _stoppingGeneration = _generation;
    _generation = '';
    connection = null;
    _catalogSnapshot = null;
    _seasonCatalogSnapshot = null;
    _health.reset();
    _heartbeatWarning = null;
    local = null;
    _connecting = false;
    _selected = '';
    _incomingSync = null;
    _manual = false;
    _syncTicket++;
    _peers = [];
    _manualPeers.clear();
    _gather?.cancel();
    _urgent?.cancel();
    final registration = _registration;
    _networkObservation.reset();
    _discoverySchedule.reset();
    _resourceMode = '';
    _networkMediaActive = false;
    _streamingUntil = Duration.zero;
    try {
      await CleanupBatch().run({
        '停止區網背景服務': () async {
          if (_foregroundActive) {
            _foregroundActive = false;
            await LanBackground.setActive(false);
          }
        },
        '停止下載分享': () async {
          await _closeDownloadShares();
        },
        '停止區網服務': () async {
          final generation = _stoppingGeneration;
          if (generation.isEmpty) return;
          await repository.lan('stop', {'generation': generation});
          if (_stoppingGeneration == generation) _stoppingGeneration = '';
        },
        '取消播放交接': () async {
          await _cancelIncomingPlayback();
        },
        '停止區網探索': () async {
          await _closeDiscovery();
        },
        '撤銷區網公告': () async {
          if (registration == null) return;
          if (_disposed) {
            await releaseExternalResource(
              '撤銷區網公告',
              () => nsd.unregister(registration),
            );
          } else {
            await nsd.unregister(registration);
          }
          if (identical(_registration, registration)) _registration = null;
        },
      });
    } finally {
      _notify();
    }
  }

  Future<void> _reconcile() async {
    if (_startingLocal) return;
    _startingLocal = true;
    try {
      await _reconcileLocal();
    } finally {
      _startingLocal = false;
    }
  }

  Future<void> _reconcileLocal() async {
    final run = _run;
    await _stop();
    if (_disposed || run != _run || !enabled) return;
    await store.ensureLanRecords();
    if (_disposed || run != _run) return;
    _sessionEpoch = store.profileEpoch;
    if (deferForegroundServiceStart) {
      _foregroundStartPending = true;
    } else {
      try {
        await LanBackground.setActive(true);
        _foregroundStartPending = false;
        _foregroundActive = true;
      } catch (failure) {
        if (failure.toString().contains('mAllowStartForeground')) {
          _foregroundStartPending = true;
          _foregroundStartDenied = true;
          await LanBackground.setMode(streaming: false, discovering: false);
          AppDiagnostics.record('lan_foreground_degraded', message: failure);
        } else {
          rethrow;
        }
      }
    }
    if (_disposed || run != _run || !enabled) {
      if (_foregroundActive) {
        _foregroundActive = false;
        await LanBackground.setActive(false);
      }
      return;
    }
    Map<String, dynamic> info;
    try {
      info = await repository.lan('start', {'config': _config()});
    } catch (_) {
      if (_foregroundActive) {
        _foregroundActive = false;
        await LanBackground.setActive(false);
      }
      rethrow;
    }
    if (_disposed || run != _run) {
      await repository.lan('stop', {'generation': info['generation']});
      return;
    }
    _generation = lanText(info['generation'], 32);
    local = LanPeer.fromJson(info);
    _scanStarted = DateTime.now();
    error = null;
    discoveryMessage = '';
    unawaited(_poll(run, _generation));
    _announcementPending = true;
    await _refreshAnnouncement();
    if (_disposed || run != _run) return;
    await rescan();
    _notify();
  }

  Future<void> rescan() => _rescanWork ??= _performRescan().whenComplete(() {
    _rescanWork = null;
  });

  Future<void> _performRescan() async {
    if (!receiving) return;
    final run = _run;
    final previous = _discovery;
    _discovery = null;
    if (previous != null) {
      await _retireDiscovery(previous);
    }
    if (_pendingScanStops.isNotEmpty) return;
    _scanStarted = DateTime.now();
    _discoverySchedule.started();
    await _updateBackgroundResources(discovering: true);
    try {
      final discovery = await nsd.startDiscovery(
        serviceType,
        ipLookupType: nsd.IpLookupType.any,
      );
      if (_disposed || run != _run) {
        await nsd.stopDiscovery(discovery);
        return;
      }
      _discovery = discovery;
      discovery.addListener(_discovered);
      _discovered();
    } catch (_) {
      _discoverySchedule.stopped();
      await _updateBackgroundResources();
      discoveryMessage = '無法自動尋找裝置。請檢查區域網路權限，或輸入對方的本機位址';
      _notify();
    }
    _gather?.cancel();
    _gather = Timer(const Duration(seconds: 3), () => _autoConnect());
  }

  void _discovered() {
    final map = <String, LanPeer>{..._manualPeers};
    final conflicted = <String>{};
    for (final service in _discovery?.services.take(128) ?? <nsd.Service>[]) {
      try {
        String text(String key) =>
            utf8.decode(service.txt?[key] ?? [], allowMalformed: false);
        final addresses = <String>[];
        for (final address in service.addresses ?? <InternetAddress>[]) {
          final host = address.address;
          addresses.add(
            host.contains(':')
                ? '[$host]:${service.port}'
                : '$host:${service.port}',
          );
        }
        final capabilities = text(
          'caps',
        ).split(',').map((value) => value.trim()).toSet();
        if (addresses.isEmpty || !capabilities.containsAll({'sync', 'play'})) {
          continue;
        }
        final peer = LanPeer.fromJson({
          'deviceId': text('id'),
          'name': text('name'),
          'pin': text('pin'),
          'kind': text('kind'),
          'port': service.port,
          'protocol': int.tryParse(text('v')),
          'addresses': addresses,
        });
        if (peer.id == local?.id) continue;
        final previous = map[peer.id];
        if (previous != null && previous.pin != peer.pin) {
          conflicted.add(peer.id);
          continue;
        }
        map[peer.id] = peer.withAddresses([
          ...peer.addresses,
          ...?previous?.addresses,
        ]);
      } catch (_) {}
    }
    for (final id in conflicted) {
      map.remove(id);
    }
    _peers = map.values.toList()..sort((a, b) => a.name.compareTo(b.name));
    _notify();
    if (DateTime.now().difference(_scanStarted) >= const Duration(seconds: 3)) {
      _gather?.cancel();
      _gather = Timer(const Duration(milliseconds: 500), () => _autoConnect());
    }
  }

  Future<LanPeer> probe(String address) async {
    await ensureEnabled();
    final response = await _native('probe', {
      'address': address.trim(),
      'requestId': lanID(),
    });
    final peer = LanPeer.fromJson(response);
    if (peer.id == local?.id) throw StateError('這是本機位址，請輸入另一台裝置的位址');
    _checkPin(peer);
    _manualPeers[peer.id] = peer;
    _discovered();
    return peer;
  }

  void _checkPin(LanPeer peer) {
    final pins = lanMap(settings['pins'] ?? {});
    final pin = pins[peer.id];
    if (pin != null && pin != peer.pin) {
      throw StateError('此裝置的身分已變更，請先核對裝置，再從裝置選單移除舊配對');
    }
  }

  Future<void> _remember(LanPeer peer, String account) async {
    final values = _checkedSettings;
    final pins = lanMap(values['pins'] ?? {});
    _checkPin(peer);
    if (!pins.containsKey(peer.id) && pins.length >= 64) {
      throw StateError('最多可記住 64 台裝置，請先移除不再使用的裝置');
    }
    pins[peer.id] = peer.pin;
    await store.saveLanSettings({
      ...values,
      'pins': pins,
      'preferred': peer.toJson(),
      'remoteAccount': account,
    });
  }

  Future<void> forget(LanPeer peer) async {
    final epoch = store.profileEpoch;
    if (connection?.peer.id == peer.id || _selected == peer.id) {
      await disconnect();
    }
    _checkUser(epoch);
    final values = {..._checkedSettings};
    final pins = lanMap(values['pins'] ?? {})..remove(peer.id);
    values['pins'] = pins;
    if (remembered?.id == peer.id) {
      values.remove('preferred');
      values.remove('remoteAccount');
    }
    await store.saveLanSettings(values);
    _retryAt = DateTime.now().add(const Duration(seconds: 5));
    _notify();
  }

  Future<void> disconnect({bool automatic = false}) {
    cancelDownloadedPlaybackLookups();
    if (!automatic) _retryAt = DateTime.now().add(const Duration(minutes: 5));
    return _disconnecting ??= _disconnect(
      automatic,
    ).whenComplete(() => _disconnecting = null);
  }

  Future<void> _disconnect(bool automatic) async {
    _pushSequence++;
    _pushing = false;
    _syncTicket++;
    _selected = '';
    connection = null;
    _incomingSync = null;
    _health.reset();
    _heartbeatWarning = null;
    _retryAt = DateTime.now().add(
      automatic ? const Duration(seconds: 5) : const Duration(minutes: 5),
    );
    try {
      await _cancelIncomingPlayback();
    } finally {
      try {
        if (receiving) await _native('disconnect');
      } finally {
        _notify();
      }
    }
  }

  String _retryFailureCode(Object error) => error is AppFailure
      ? error.code
      : error is FormatException
      ? 'lan_protocol'
      : 'unknown';

  Future<void> connect(LanPeer peer, {bool automatic = false}) async {
    final epoch = store.profileEpoch;
    await _disconnecting;
    await ensureEnabled();
    _checkUser(epoch);
    if (connection?.peer.id == peer.id && connection?.peer.pin == peer.pin) {
      return;
    }
    if (_connecting || _pairing != null) throw StateError('正在連線裝置，請稍候');
    _checkPin(peer);
    retryPolicy.observe(peer.id, peer.addresses);
    if (!automatic) retryPolicy.manual(peer.id);
    if (automatic && !retryPolicy.ready(peer.id)) {
      throw AppFailure('等待裝置重試，亦可手動重新連線', code: 'lan_retry_wait');
    }
    final addresses = retryPolicy.candidates(
      peer.id,
      peer.addresses,
      automatic: automatic,
    );
    if (addresses.isEmpty) {
      throw AppFailure('目前沒有可用的裝置位址', code: 'lan_retry_wait');
    }
    if (connection != null) await disconnect();
    _checkUser(epoch);
    final run = _run;
    _selected = peer.id;
    _connecting = true;
    error = null;
    _notify();
    try {
      final grant = await _native('allow', {
        'deviceId': peer.id,
        'pin': peer.pin,
      });
      if (_disposed || run != _run || _selected != peer.id || !receiving) {
        throw StateError('連線已取消');
      }
      Object? lastError, trustError;
      for (final address in addresses) {
        try {
          final data = await _native('request', {
            'deviceId': peer.id,
            'pin': peer.pin,
            'address': address,
            'path': 'pair',
            'timeoutMs': 8000,
            'requestId': lanID(),
            'payload': {
              ...local!.toJson(),
              ..._peerConfig(),
              'returnToken': grant['token'],
              'expectedAccount': automatic && remembered?.id == peer.id
                  ? settings['remoteAccount']
                  : null,
            },
          });
          if (_disposed || run != _run || _selected != peer.id) {
            throw StateError('連線已取消');
          }
          final remote = _connection(peer, address, data);
          await _remember(peer, remote.account);
          try {
            final visible = data['visibleSources'];
            if (visible is List) {
              store.applyLanVisibleSources(lanSources(visible).toList());
            }
          } catch (_) {}
          if (_disposed || run != _run || _selected != peer.id) {
            throw StateError('連線已取消');
          }
          connection = remote;
          retryPolicy.succeeded(peer.id, address);
          _healthy();
          syncMessage = autoSync && remote.autoSync
              ? '已連線，等待同步'
              : '已連線，自動同步已暫停';
          _retryAt = DateTime(2000);
          _lastAutomatic = DateTime(2000);
          _notify();
          flush();
          return;
        } catch (failure) {
          lastError = failure;
          if (_disposed || run != _run) rethrow;
          final code = _retryFailureCode(failure);
          if (LanRetryPolicy.terminal(code)) trustError ??= failure;
          if (!LanRetryPolicy.busy(code)) {
            retryPolicy.endpointFailed(peer.id, address);
          }
        }
      }
      throw trustError ?? lastError ?? StateError('尚未解析出裝置可用位址');
    } catch (failure) {
      if (run == _run) {
        error = failure.toString();
        if (connection?.peer.id != peer.id) {
          _selected = '';
          await _native(
            'disconnect',
          ).catchError((Object _) => <String, dynamic>{});
        }
        retryPolicy.failed(peer.id, _retryFailureCode(failure));
        _retryAt = DateTime(2000);
      }
      rethrow;
    } finally {
      if (run == _run) _connecting = false;
      _notify();
    }
  }

  LanConnection _connection(
    LanPeer peer,
    String address,
    Map<String, dynamic> data,
  ) {
    final token = lanText(data['token'], 64);
    final account = lanText(data['account'], 32);
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(token) ||
        !RegExp(r'^[a-f0-9]{32}$').hasMatch(account)) {
      throw const FormatException('連線工作階段無效');
    }
    return LanConnection(
      peer: peer,
      address: address,
      token: token,
      account: account,
      user: lanText(data['user'], 80),
      sources: lanSources(
        data['sourceOptions'] ?? data['sources'],
        advertised: true,
      ),
      autoSync: data['autoSync'] == true,
      mediaCatalog: intValue(data['mediaCatalog']),
      mediaTransport: intValue(data['mediaTransport']),
      fileTransfer: intValue(data['fileTransfer']),
    );
  }

  Future<void> _autoConnect() async {
    if (_disposed ||
        !receiving ||
        connection != null ||
        _connecting ||
        _disconnecting != null ||
        DateTime.now().isBefore(_retryAt)) {
      return;
    }
    try {
      final previous = remembered;
      final peer = previous == null
          ? (_peers.length == 1 ? _peers.single : null)
          : _peers.where((peer) => peer.id == previous.id).firstOrNull ??
                previous;
      if (peer == null) return;
      retryPolicy.observe(peer.id, peer.addresses);
      if (!retryPolicy.ready(peer.id)) return;
      if (previous == null &&
          local!.id.compareTo(peer.id) > 0 &&
          DateTime.now().difference(_scanStarted) <
              const Duration(seconds: 7)) {
        return;
      }
      await connect(peer, automatic: true);
    } catch (failure) {
      error = failure.toString();
      _notify();
    }
  }

  Future<Map<String, dynamic>> _pair(Map<String, dynamic> event) async {
    if (_pairing != null) throw StateError('接收裝置正在建立連線，請稍後重試');
    final ticket = Object();
    _pairing = ticket;
    try {
      return await _acceptPair(event);
    } finally {
      if (identical(_pairing, ticket)) _pairing = null;
    }
  }

  Future<Map<String, dynamic>> _acceptPair(Map<String, dynamic> event) async {
    final body = lanMap(event['payload']);
    final peer = LanPeer.fromJson(body);
    if (peer.id != event['peerId'] || peer.pin != event['pin']) {
      throw StateError('裝置身分不一致');
    }
    _checkPin(peer);
    if (body['expectedAccount'] != null &&
        body['expectedAccount'] != store.lanDocument.replica) {
      throw StateError('對方已切換使用者，請重新選擇裝置');
    }
    if (connection != null && connection!.peer.id != peer.id ||
        _connecting && _selected.isNotEmpty && _selected != peer.id) {
      throw StateError('接收裝置已有其他連線，目前連線不會被取代');
    }
    final port = peer.port;
    final host = lanText(event['host'], 128);
    final address = host.contains(':') ? '[$host]:$port' : '$host:$port';
    final resolved = peer.withAddresses([address, ...peer.addresses]);
    final reverse = _connection(resolved, address, {
      ...body,
      'token': body['returnToken'],
    });
    if (connection != null && connection!.account != reverse.account) {
      throw StateError('此裝置已切換使用者，請先中斷舊連線');
    }
    final run = _run;
    final grant = await _native('allow', {
      'deviceId': peer.id,
      'pin': peer.pin,
    });
    if (run != _run || !receiving) throw StateError('目前使用者已變更，請重新連線');
    await _remember(resolved, reverse.account);
    if (run != _run || !receiving) throw StateError('目前使用者已變更，請重新連線');
    connection = reverse;
    try {
      final visible = body['visibleSources'];
      if (visible is List) {
        store.applyLanVisibleSources(lanSources(visible).toList());
      }
    } catch (_) {}
    _healthy();
    _selected = peer.id;
    _lastAutomatic = DateTime(2000);
    syncMessage = autoSync && reverse.autoSync ? '已連線，等待同步' : '已連線，自動同步已暫停';
    _notify();
    _urgent?.cancel();
    _urgent = Timer(const Duration(seconds: 1), flush);
    return {..._peerConfig(), 'token': grant['token']};
  }

  Future<void> _poll(int run, String generation) async {
    while (!_disposed && run == _run && _generation == generation) {
      try {
        final data = await repository.lan('poll', {'generation': generation});
        if (run != _run || _disposed) return;
        if (data['event'] != null) {
          unawaited(_event(lanMap(data['event']), run, generation));
        } else {
          await Future<void>.delayed(const Duration(milliseconds: 500));
        }
      } catch (failure) {
        if (_disposed || run != _run) return;
        error = failure.toString();
        _notify();
        await Future<void>.delayed(const Duration(seconds: 1));
      }
    }
  }

  Future<void> _event(
    Map<String, dynamic> event,
    int run,
    String generation,
  ) async {
    Object? result;
    String failure = '';
    try {
      if (run != _run ||
          store.locked ||
          store.profileEpoch != _sessionEpoch ||
          _disconnecting != null) {
        throw StateError('接收已關閉或目前使用者已變更');
      }
      final path = event['path'];
      if (path == 'pair') {
        result = await _pair(event);
      } else {
        final remote = connection;
        if (remote == null ||
            remote.peer.id != event['peerId'] ||
            remote.peer.pin != event['pin']) {
          throw StateError('請先連線此裝置');
        }
        _healthy();
        final body = lanMap(event['payload']);
        if (path == 'status') {
          if (body['flush'] == true) _queueAutomatic();
          final scope = _scope(remote);
          final hash = store.lanDocument.hashFor(scope);
          if (body['synced'] is String && body['hash'] == hash && !syncing) {
            lastSync = DateTime.now();
            final conflicts = conflictCount;
            syncMessage = conflicts == 0
                ? '雙方記錄已同步'
                : '記錄已同步 · $conflicts 項衝突待處理';
            _notify();
          }
          result = {
            ..._peerConfig(),
            'manual': _manual,
            'syncing': syncing,
            'playing': playbackHost?.title ?? '',
            'hash': hash,
          };
        } else if (path is String && path.startsWith('sync/')) {
          final completer = Completer<Object?>();
          _inboundWrites = _inboundWrites.catchError((Object _) {}).then((
            _,
          ) async {
            try {
              if (run != _run || connection != remote) {
                throw StateError('裝置連線已變更');
              }
              completer.complete(await _receiveSync(path, body, remote));
            } catch (error, stack) {
              completer.completeError(error, stack);
            }
          });
          result = await completer.future;
        } else if (path == 'media/transfer/prepare') {
          result = await _prepareFileTransfer(
            body,
            remote,
            lanText(event['host'], 128),
          );
        } else if (path == 'media/transfer/status') {
          result = await _filePreparationStatus(body, remote);
        } else if (path == 'media/transfer/verify') {
          result = await _startFileVerification(body, remote);
        } else if (path == 'media/transfer/commit') {
          result = await _commitFileMove(body, remote);
        } else if (path == 'media/catalog') {
          result = await _downloadCatalog(body, remote);
        } else if (path == 'covers/fetch') {
          result = await _native('coverSyncFetch', {
            'drama': lanCompactDrama(lanDrama(body['drama'])).toJson(),
          });
        } else if (path == 'media/prepare') {
          result = await _shareDownload(
            body,
            remote,
            lanText(event['host'], 128),
          );
        } else if (path == 'media/renew') {
          final share = _downloadShares[lanText(body['token'], 32)];
          if (share == null ||
              share.remote != remote ||
              !store.allowsSource(share.source)) {
            throw StateError('分享已過期');
          }
          share.used = DateTime.now();
          result = {};
        } else if (path == 'media/release') {
          await _releaseDownloadShare(lanText(body['token'], 32));
          result = {};
        } else if (path is String && path.startsWith('play/')) {
          result = await _receivePlayback(path, body, remote);
        } else {
          throw StateError('不支援此裝置操作');
        }
      }
    } catch (error) {
      failure = error.toString();
    }
    final acknowledgement = await repository
        .lan('respond', {
          'generation': generation,
          'eventId': event['id'],
          'payload': result ?? {},
          'error': failure,
        })
        .catchError((Object error) {
          AppDiagnostics.record('lan_response_unconfirmed', message: error);
          return <String, dynamic>{};
        });
    if (acknowledgement['accepted'] == false &&
        result is Map &&
        {
          'media/prepare',
          'media/transfer/prepare',
          'media/transfer/verify',
        }.contains(event['path'])) {
      final token = result['token'];
      if (token is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(token)) {
        await _releaseDownloadShare(token).catchError((Object error) {
          AppDiagnostics.record(
            'lan_unclaimed_share_release_failed',
            message: error,
          );
        });
      }
    }
  }

  Future<Map<String, dynamic>> _request(
    String path,
    Map<String, dynamic> payload, {
    String owner = '',
    int timeoutMs = 0,
    bool allowStale = false,
    Set<String>? requestGroup,
    String? address,
  }) async {
    final remote = connection;
    if (remote == null || !receiving) throw StateError('請先連線裝置');
    final run = _run;
    final request = lanID();
    return _requests.track(
      request,
      () async {
        Object? lastBusy;
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            final result = await _native('request', {
              'deviceId': remote.peer.id,
              'pin': remote.peer.pin,
              'address': address ?? remote.address,
              'token': remote.token,
              'path': path,
              if (timeoutMs > 0) 'timeoutMs': timeoutMs,
              'payload': payload,
              'requestId': request,
            });
            if (!allowStale &&
                (_disposed ||
                    run != _run ||
                    connection != remote ||
                    store.profileEpoch != _sessionEpoch)) {
              throw StateError('裝置或使用者已變更，請重新操作');
            }
            return result;
          } on AppFailure catch (failure) {
            if (failure.code != 'lan_busy' || attempt == 2) rethrow;
            lastBusy = failure;
            await Future<void>.delayed(Duration(seconds: attempt + 1));
            if (_disposed || run != _run || connection != remote) {
              throw StateError('裝置或使用者已變更，請重新操作');
            }
          }
        }
        throw lastBusy ?? StateError('區網裝置暫時無法回應');
      },
      owner: owner,
      group: requestGroup,
    );
  }

  void flush() {
    if (_disposed || !receiving || connection == null || !autoSync) return;
    if (_leader) {
      _queueAutomatic(bypassCooldown: true);
    } else {
      unawaited(
        _request('status', {
          'flush': true,
        }).catchError((Object _) => <String, dynamic>{}),
      );
    }
  }

  bool get _leader =>
      local != null &&
      connection != null &&
      local!.id.compareTo(connection!.peer.id) < 0;

  void _queueAutomatic({bool bypassCooldown = false}) {
    if (!_leader ||
        !autoSync ||
        connection?.autoSync != true ||
        _manual ||
        syncing ||
        _disposed) {
      return;
    }
    if (!bypassCooldown &&
        DateTime.now().difference(_lastAutomatic) <
            const Duration(seconds: 3)) {
      return;
    }
    _lastAutomatic = DateTime.now();
    final run = _run;
    unawaited(
      synchronize(automatic: true).catchError((Object failure) {
        if (run != _run || _disposed) return;
        syncMessage = '等待重试 · $failure';
        _notify();
      }),
    );
  }

  bool _terminalHeartbeat(Object error) =>
      error is AppFailure &&
      {'lan_identity', 'lan_session', 'lan_account'}.contains(error.code);

  Future<String?> _probeBackupAddresses(LanConnection remote) async {
    final candidates = {
      ...?_peers
          .where(
            (peer) => peer.id == remote.peer.id && peer.pin == remote.peer.pin,
          )
          .firstOrNull
          ?.addresses,
      ...remote.peer.addresses,
    }.where((address) => address != remote.address).take(4).toList();
    if (candidates.isEmpty) return null;
    const slow = Duration(seconds: 99);
    final results = await Future.wait(
      candidates.map((address) async {
        final started = DateTime.now();
        try {
          await _request('status', {}, timeoutMs: 6000, address: address);
          return (
            address: address,
            elapsed: DateTime.now().difference(started),
          );
        } catch (_) {
          return (address: address, elapsed: slow);
        }
      }),
    );
    final best = results.reduce((a, b) => a.elapsed <= b.elapsed ? a : b);
    return best.elapsed == slow ? null : best.address;
  }

  Future<Map<String, dynamic>> _heartbeat(LanConnection remote) async {
    final livePeer = _peers
        .where(
          (peer) => peer.id == remote.peer.id && peer.pin == remote.peer.pin,
        )
        .firstOrNull;
    final alternatives = {
      ...?livePeer?.addresses,
      ...remote.peer.addresses,
    }.where((address) => address != remote.address).toList();
    final addresses = [
      remote.address,
      if (alternatives.isNotEmpty)
        alternatives[_alternateAddress++ % alternatives.length],
    ];
    Object? lastFailure;
    for (final address in addresses) {
      try {
        final data = await _request(
          'status',
          {},
          timeoutMs: 6000,
          address: address,
        );
        if (data['account'] != remote.account) {
          throw AppFailure('對方已切換使用者，請重新選擇裝置', code: 'lan_account');
        }
        if (remote.address != address) {
          remote.address = address;
          AppDiagnostics.record('lan_address_recovered');
        }
        return data;
      } catch (failure) {
        if (_terminalHeartbeat(failure) || connection != remote || !receiving) {
          rethrow;
        }
        if (failure is AppFailure &&
            {
              'lan_busy',
              'lan_local_busy',
              'native_busy',
              'queue_timeout',
            }.contains(failure.code)) {
          rethrow;
        }
        lastFailure = failure;
      }
    }
    throw lastFailure ?? StateError('區網裝置暫時無法回應');
  }

  Future<void> _tick() async {
    if (_disposed || !enabled || store.locked) return;
    if (!receiving) {
      await _recoverLocalReceiver();
      return;
    }
    await _checkLocalNetwork();
    if (_disposed || !receiving) return;
    await _maintainDiscovery();
    await _updateBackgroundResources();
    if (_incomingSync != null &&
        DateTime.now().difference(_incomingSync!.updated) >
            const Duration(minutes: 2)) {
      _incomingSync = null;
      syncMessage = '上次同步未提交，原記錄已保留';
      _notify();
    }
    await _expireIncomingPlayback();
    if (connection == null) {
      await _autoConnect();
      return;
    }
    if (_pinging) return;
    _pinging = true;
    final remote = connection;
    try {
      final data = await _heartbeat(remote!);
      if (_disposed || connection != remote || !receiving) return;
      if (data['account'] != remote.account) {
        throw AppFailure('對方已切換使用者，請重新選擇裝置', code: 'lan_account');
      }
      final recovering = _health.failures > 0 || _heartbeatWarning != null;
      _healthy();
      if (recovering) {
        AppDiagnostics.record('lan_heartbeat_recovered');
        _notify();
      }
      remote.autoSync = data['autoSync'] == true;
      if (data['manual'] != true &&
          DateTime.now().difference(_lastAutomatic) >=
              const Duration(seconds: 3)) {
        if (data['hash'] != store.lanDocument.hashFor(_scope(remote))) {
          _queueAutomatic();
        } else if (autoSync && remote.autoSync && !_manual && !syncing) {
          _lastAutomatic = DateTime.now();
          final conflicts = conflictCount;
          syncMessage = conflicts == 0
              ? '雙方記錄已同步'
              : '記錄已同步 · $conflicts 項衝突待處理';
          lastSync ??= DateTime.now();
          _notify();
        }
      }
    } catch (failure) {
      if (connection == remote && receiving && !_disposed) {
        final code = failure is AppFailure ? failure.code : '';
        final localBusy = {
          'native_busy',
          'queue_timeout',
          'lan_local_busy',
          'lan_busy',
        }.contains(code);
        final terminal = {
          'lan_identity',
          'lan_session',
          'lan_account',
        }.contains(code);
        final lost = terminal || !localBusy && _health.missed();
        if (!terminal && !localBusy && !lost && _health.failures == 2) {
          final backup = await _probeBackupAddresses(remote!);
          if (backup != null &&
              !_disposed &&
              connection == remote &&
              receiving) {
            remote.address = backup;
            _health.reset();
            _heartbeatWarning = '已改用備援位址 $backup 續用連線';
            error = _heartbeatWarning;
            AppDiagnostics.record(
              'lan_heartbeat_backup_address',
              metrics: {'address': backup},
            );
            _notify();
            return;
          }
        }
        AppDiagnostics.record(
          'lan_heartbeat_failed',
          code: code,
          message: {
            'failures': _health.failures,
            'disconnect': lost,
            'error': failure,
          },
        );
        if (lost) {
          error = failure.toString();
          syncMessage = '連線中斷，重新連線後補齊';
          await disconnect(automatic: true);
        } else {
          _heartbeatWarning = localBusy
              ? '裝置暫時忙碌，保留區網連線並稍後檢查'
              : '區網回應暫時中斷，保留連線並重試（${_health.failures}/3）';
          error = _heartbeatWarning;
        }
        _notify();
      }
    } finally {
      _pinging = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && enabled && !_disposed) {
      if (_foregroundStartPending && !store.locked) {
        _foregroundStartPending = false;
        _foregroundStartDenied = false;
        unawaited(
          LanBackground.setActive(true)
              .then((_) {
                _foregroundActive = true;
              })
              .catchError((Object error) {
                _foregroundStartPending = true;
                if (error.toString().contains('mAllowStartForeground')) {
                  _foregroundStartDenied = true;
                }
                AppDiagnostics.record(
                  'lan_foreground_start_failed',
                  message: error,
                );
              }),
        );
      }
      unawaited(
        refreshConnection().catchError((Object error) {
          AppDiagnostics.record('lan_resume_failed', message: error);
        }),
      );
    }
  }

  @override
  void dispose() {
    cancelDownloadedPlaybackLookups();
    _disposed = true;
    _run++;
    _syncTicket++;
    store.removeListener(_storeChanged);
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _gather?.cancel();
    _urgent?.cancel();
    unawaited(close().catchError((Object _) {}));
    super.dispose();
  }

  Future<void>? _closingLink;
  Future<void> close() => _closingLink ??= _closeLink().catchError((
    Object error,
    StackTrace stack,
  ) {
    _closingLink = null;
    Error.throwWithStackTrace(error, stack);
  });
  Future<void> _closeLink() async {
    cancelDownloadedPlaybackLookups();
    _disposed = true;
    _timer?.cancel();
    _gather?.cancel();
    _urgent?.cancel();
    _run++;
    _syncTicket++;
    await _lifecycle.catchError((Object _) {});
    await _stop();
  }
}

class LanPeerCatalogPreview {
  const LanPeerCatalogPreview({
    required this.ok,
    required this.total,
    required this.titles,
  }) : message = '';

  const LanPeerCatalogPreview.failed(this.message)
    : ok = false,
      total = 0,
      titles = const [];

  final bool ok;
  final int total;
  final List<String> titles;
  final String message;
}
