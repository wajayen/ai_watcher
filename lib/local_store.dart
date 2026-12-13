import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_profiles.dart';
import 'local_snapshot.dart';
import 'models.dart';
import 'playback_preferences.dart';
import 'download_preferences.dart';
import 'catalog_sort.dart';
import 'follow_state.dart';
import 'lan_sync_models.dart';
import 'local_database.dart';
import 'watch_history.dart';
import 'app_diagnostics.dart';

part 'local_store_sync.dart';

class LocalStore extends ChangeNotifier {
  LocalStore(SharedPreferences preferences)
    : this._(
        preferences,
        LocalDatabase.open,
        rebuildDatabase: LocalDatabase.recover,
      );

  @visibleForTesting
  LocalStore.forTesting(
    SharedPreferences preferences, {
    Future<LocalDatabase> Function()? openDatabase,
  }) : this._(preferences, openDatabase);

  LocalStore._(
    this.preferences,
    Future<LocalDatabase> Function()? openDatabase, {
    this.rebuildDatabase,
  }) : _allowMemoryJournal = openDatabase == null {
    _initialize();
    ready = openDatabase == null
        ? Future<void>.value()
        : _initializeDatabase(openDatabase);
  }

  final Future<LocalDatabase> Function(Map<String, Object>)? rebuildDatabase;
  final SharedPreferences preferences;
  late final Future<void> ready;
  final bool _allowMemoryJournal;
  LocalDatabase? _memoryJournal;
  LocalDatabase? _database;
  Future<Map<String, String>> transferJournal(Map<String, Object?> data) async {
    await ready;
    final database =
        _database ??
        (_allowMemoryJournal
            ? (_memoryJournal ??= LocalDatabase.inMemory())
            : null);
    if (database == null) throw StateError('恢復資料庫尚未就緒');
    return database.transferJournal(data);
  }

  LocalSnapshot? _snapshot;
  LanDocument? _lanDocumentCache;
  int _lanRevision = 0;
  int _lanUrgentRevision = 0;
  int get lanRevision => _lanRevision;
  int get lanUrgentRevision => _lanUrgentRevision;
  final Map<String, WatchEntry> _history = {};
  final Map<String, Drama> _favorites = {};
  final Map<String, FollowState> _followStates = {};
  Future<void> _writes = Future<void>.value();
  ({
    LocalSnapshot snapshot,
    Map<String, Object> values,
    bool replace,
    bool sync,
  })?
  _pendingSave;
  String? saveFailure;
  Future<void> retrySave() => _queue(() async {});

  Future<void> _retryPendingSave() async {
    final pending = _pendingSave;
    if (pending == null) return;
    final previousId = _current;
    final previousProfiles = _string('profiles');
    final previousLocked = locked;
    try {
      await pending.snapshot.commit(pending.values, replace: pending.replace);
    } catch (error) {
      saveFailure = '本機資料仍未保存：${AppDiagnostics.sanitize(error)}';
      _notify();
      rethrow;
    }
    _pendingSave = null;
    saveFailure = null;
    if (pending.sync) {
      _lanRevision++;
      _lanUrgentRevision++;
    }
    _initialize();
    if (_configurationError == null &&
        _current == previousId &&
        previousProfiles == _string('profiles')) {
      _locked = previousLocked;
    } else {
      _epoch++;
    }
    _notify();
  }

  List<LocalProfile> _profiles = [];
  String _current = 'default';
  bool _locked = false;
  bool _disposed = false;
  Future<void>? _closing;
  Future<void> get closed => _closing ?? Future<void>.value();
  String? _configurationError;
  int _epoch = 0;
  int _failures = 0;
  DateTime _retryAfter = DateTime(2000);

  Future<void> _initializeDatabase(
    Future<LocalDatabase> Function() openDatabase,
  ) async {
    final legacyValues = _snapshot?.values ?? <String, Object>{};
    LocalDatabase? opened;
    try {
      final database = await openDatabase();
      opened = database;
      if (_disposed) {
        await database.close();
        return;
      }
      final storedValues = await database.readValues();
      if (storedValues.isEmpty &&
          legacyValues.isEmpty &&
          _configurationError != null) {
        _database = database;
        return;
      }
      if (storedValues.isEmpty && legacyValues.isNotEmpty) {
        await database.commit(legacyValues);
      }
      if (_disposed) {
        await database.close();
        return;
      }
      _database = database;
      _snapshot = LocalSnapshot.fromValues(
        preferences,
        database,
        storedValues.isEmpty ? legacyValues : storedValues,
      );
      _initialize();
      _notify();
    } catch (_) {
      await opened?.close();
      if (identical(_database, opened)) _database = null;
      if (_disposed) return;
      _block('本機資料庫無法讀取，已鎖定資料避免覆寫。請重新啟動或使用備份還原。');
    }
  }

  void _initialize() {
    try {
      _snapshot ??= LocalSnapshot(preferences);
      final raw = _snapshot!.getString('profiles');
      if (raw == null &&
          (_snapshot!.getString('activeProfile') != null ||
              _snapshot!.values.keys.any(
                (key) => key.startsWith('profile.'),
              ))) {
        throw const FormatException('既有使用者設定遺失');
      }
      _profiles = raw == null
          ? [const LocalProfile(id: 'default', name: '管理员', admin: true)]
          : _readProfiles(jsonDecode(raw));
      _current = _snapshot!.getString('activeProfile') ?? 'default';
      if (!_profiles.any((profile) => profile.id == _current)) {
        _current = _profiles.firstWhere((profile) => profile.admin).id;
      }
      _configurationError = null;
      _locked = profile.protected;
      _loadLibrary();
    } catch (_) {
      _block('本機使用者設定損毀，已鎖定存取。原始記錄已保留，請重新讀取或從備份還原。');
    }
  }

  static List<LocalProfile> _readProfiles(dynamic records) {
    final profiles = (records as List)
        .map(
          (row) => LocalProfile.fromJson(Map<String, dynamic>.from(row as Map)),
        )
        .toList();
    if (profiles.isEmpty ||
        profiles.length > 20 ||
        profiles.map((profile) => profile.id).toSet().length !=
            profiles.length ||
        profiles.where((profile) => profile.admin).length != 1 ||
        (profiles.length > 1 &&
            !profiles.firstWhere((profile) => profile.admin).protected)) {
      throw const FormatException('使用者設定無效');
    }
    return profiles;
  }

  void _block(String message) {
    _configurationError = message;
    _locked = true;
    _profiles = [
      const LocalProfile(id: 'default', name: '設定待還原', download: false),
    ];
    _current = 'default';
    _history.clear();
    _favorites.clear();
    _followStates.clear();
    _epoch++;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  String? _string(String key) => _snapshot?.getString(key);
  bool? _bool(String key) => _snapshot?.getBool(key);
  String _key(String key, [String? id]) =>
      (id ?? _current) == 'default' ? key : 'profile.${id ?? _current}.$key';
  String? get configurationError => _configurationError;
  List<LocalProfile> get profiles => List.unmodifiable(_profiles);
  LocalProfile get profile =>
      _profiles.firstWhere((profile) => profile.id == _current);
  bool get locked => _locked || _configurationError != null;
  int get profileEpoch => _epoch;
  bool get canDownload => !locked && (profile.admin || profile.download);
  bool allowsSource(String source) =>
      !locked && SourceSite.isAvailable(source) && profile.allows(source);
  List<SourceSite> get sources =>
      SourceSite.values.where((site) => allowsSource(site.id)).toList();
  Set<String> _visibleSourceIDs(String profileID) {
    final selected = _string(_key('visibleSources', profileID));
    final permitted = _profiles
        .firstWhere((entry) => entry.id == profileID)
        .sources;
    final allowed = SourceSite.values
        .where(
          (site) =>
              _profiles.firstWhere((entry) => entry.id == profileID).admin ||
              permitted.contains(site.id),
        )
        .map((site) => site.id)
        .toSet();
    if (selected == null) return allowed;
    try {
      final saved = (jsonDecode(selected) as List).whereType<String>();
      final visible = saved.where(allowed.contains).toSet();
      return visible.isEmpty && saved.any(SourceSite.retiredIDs.contains)
          ? allowed
          : visible;
    } catch (_) {
      return allowed;
    }
  }

  Set<String> get visibleSourceIDs =>
      locked ? const {} : _visibleSourceIDs(_current);
  List<SourceSite> get visibleSources =>
      sources.where((site) => visibleSourceIDs.contains(site.id)).toList();
  bool isSourceVisible(String source) => visibleSourceIDs.contains(source);

  void _loadLibrary() {
    _lanDocumentCache = null;
    _history.clear();
    _favorites.clear();
    _followStates.clear();
    if (_configurationError != null) return;
    _history.addAll(WatchHistory.decode(_string(_key('history'))));
    for (final row in readJsonList(_string(_key('favorites')))) {
      try {
        final drama = Drama.fromJson(row);
        _favorites[drama.id] = drama;
      } catch (_) {}
    }
    Map<String, dynamic> states = {};
    try {
      states = Map<String, dynamic>.from(
        jsonDecode(_string(_key('followStates')) ?? '{}') as Map,
      );
    } catch (_) {}
    for (final drama in _favorites.values) {
      try {
        _followStates[drama.id] = FollowState.fromJson(
          Map<String, dynamic>.from(states[drama.id] as Map),
        );
      } catch (_) {
        _followStates[drama.id] = FollowState.initial(
          drama,
          _history[drama.id],
        );
      }
    }
  }

  List<WatchEntry> get history => WatchHistory.recent(
    _history.values.where((entry) => allowsSource(entry.drama.source)),
  );
  List<Drama> get favorites => _favorites.values
      .where((drama) => allowsSource(drama.source))
      .toList()
      .reversed
      .toList();
  WatchEntry? watched(String id) {
    WatchEntry? entry = _history[id];
    if (entry == null && isFavorite(id)) {
      try {
        entry = lanDocument.records[id]?.watch;
      } catch (_) {}
    }
    return entry != null && allowsSource(entry.drama.source) ? entry : null;
  }

  bool isFavorite(String id) =>
      _favorites[id] != null && allowsSource(_favorites[id]!.source);
  FollowState? following(String id) =>
      isFavorite(id) ? _followStates[id] : null;
  bool get hideVip =>
      _configurationError == null ? _bool(_key('hideVip')) ?? true : true;
  String get displayMode {
    final value = _configurationError == null ? _string('displayMode') : null;
    return {'auto', 'television', 'standard'}.contains(value) ? value! : 'auto';
  }

  String get themeMode {
    final value = _configurationError == null ? _string('themeMode') : null;
    return {'light', 'dark', 'system'}.contains(value) ? value! : 'system';
  }

  bool get autoExport => !locked && (_bool('autoExport') ?? false);
  bool get exportPosters => !locked && (_bool('exportPosters') ?? false);
  String get source {
    if (locked) return '';
    final value = _string(_key('source')) ?? '';
    return visibleSources.any((site) => site.id == value)
        ? value
        : visibleSources.firstOrNull?.id ?? '';
  }

  DownloadPreferences get downloadPreferences {
    if (locked) return const DownloadPreferences();
    try {
      return DownloadPreferences.fromJson(
        jsonDecode(_string(_key('downloadPreferences')) ?? '{}')
            as Map<String, dynamic>,
      );
    } catch (_) {
      return const DownloadPreferences();
    }
  }

  PlaybackPreferences get playbackPreferences {
    if (locked) return const PlaybackPreferences();
    try {
      return PlaybackPreferences.fromJson(
        jsonDecode(_string(_key('playback')) ?? '{}') as Map<String, dynamic>,
      );
    } catch (_) {
      return const PlaybackPreferences();
    }
  }

  CatalogView get catalogView {
    if (locked) return const CatalogView();
    try {
      return CatalogView.fromJson(
        Map<String, dynamic>.from(
          jsonDecode(_string(_key('catalogView')) ?? '{}') as Map,
        ),
      );
    } catch (_) {
      return const CatalogView();
    }
  }

  List<String> get recentSearches {
    if (locked) return const [];
    try {
      return (jsonDecode(_string(_key('recentSearches')) ?? '[]') as List)
          .whereType<String>()
          .take(20)
          .toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> setCatalogView(CatalogView value) =>
      _setting(_key('catalogView'), jsonEncode(value.toJson()));

  Future<void> setCatalogSource(String source, {required bool allSources}) {
    final epoch = _epoch;
    return _queue(() async {
      if (!isSourceVisible(source) || epoch != _epoch) {
        throw StateError('目前使用者沒有此站源權限');
      }
      await _commit({
        _key('source'): source,
        _key('catalogView'): jsonEncode(
          catalogView.copyWith(allSources: allSources).toJson(),
        ),
      });
      _notify();
    });
  }

  Future<void> rememberSearch(String text) {
    final query = text.trim();
    if (query.isEmpty || query.runes.length > 80) return Future.value();
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final entries = [
        query,
        ...recentSearches.where(
          (entry) => normalizedSearchText(entry) != normalizedSearchText(query),
        ),
      ].take(20).toList();
      await _commit({_key('recentSearches'): jsonEncode(entries)});
      _notify();
    });
  }

  Future<void> clearRecentSearches() => _setting(_key('recentSearches'), '[]');

  Future<void> _commit(
    Map<String, Object> changes, {
    Iterable<String> remove = const [],
    bool replace = false,
    bool trackSync = true,
    bool syncUrgent = true,
    Set<String> clearSyncProgress = const {},
  }) async {
    await ready;
    final snapshot = _snapshot;
    if (snapshot == null) throw StateError('請先還原本機設定');
    final values = replace ? <String, Object>{} : snapshot.values;
    for (final key in remove) {
      values.remove(key);
    }
    values.addAll(changes);
    if (trackSync && !replace) {
      _trackLanChanges(
        values,
        keys: {...changes.keys, ...remove},
        clearProgress: clearSyncProgress,
      );
    }
    values.putIfAbsent(
      'profiles',
      () => jsonEncode(_profiles.map((profile) => profile.toJson()).toList()),
    );
    values.putIfAbsent('activeProfile', () => _current);
    try {
      await snapshot.commit(values, replace: replace);
      if (trackSync &&
          !replace &&
          {...changes.keys, ...remove}.any(
            (key) =>
                key == _key('favorites') ||
                key == _key('history') ||
                key == _key('followStates'),
          )) {
        _lanRevision++;
        if (syncUrgent) _lanUrgentRevision++;
      }
    } catch (error) {
      final labels = <String>{
        for (final key in {...changes.keys, ...remove})
          if (key.contains('history'))
            '觀看進度'
          else if (key.contains('favorites') || key.contains('followStates'))
            '追劇收藏'
          else if (key.contains('lan'))
            '區網記錄'
          else
            '使用者設定',
      };
      saveFailure = '${labels.join('、')}尚未保存：${AppDiagnostics.sanitize(error)}';
      if (error is SnapshotRecoveryRequired) {
        _block(error.toString());
      } else {
        _pendingSave = (
          snapshot: snapshot,
          values: Map.of(values),
          replace: replace,
          sync: trackSync && !replace,
        );
      }
      _notify();
      rethrow;
    }
  }

  Future<void> _setting(String key, Object value, {bool admin = false}) {
    final epoch = _epoch;
    return _queue(() async {
      if (admin) _requireAdmin();
      if (locked || epoch != _epoch) throw StateError('目前使用者已變更，請重試');
      await _commit({key: value});
      _notify();
    });
  }

  Future<void> setExportPosters(bool value) =>
      _setting('exportPosters', value, admin: true);
  Future<void> setAutoExport(bool value) =>
      _setting('autoExport', value, admin: true);
  Future<void> setHideVip(bool value) => _setting(_key('hideVip'), value);
  Future<void> setSource(String value) {
    if (!allowsSource(value)) return Future.error(StateError('目前使用者沒有此站源權限'));
    return _setting(_key('source'), value);
  }

  Future<void> setSourceVisible(String source, bool visible) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(source) || epoch != _epoch) {
        throw StateError('目前使用者沒有此站源權限');
      }
      final selected = visibleSourceIDs;
      if (visible) {
        selected.add(source);
      } else {
        selected.remove(source);
      }
      final changes = <String, Object>{
        _key('visibleSources'): jsonEncode(selected.toList()),
      };
      if (!visible && _string(_key('source')) == source) {
        changes[_key('source')] = selected.firstOrNull ?? '';
      }
      await _commit(changes);
      _notify();
    });
  }

  Future<void> setDisplayMode(String value) =>
      {'auto', 'television', 'standard'}.contains(value)
      ? _setting('displayMode', value)
      : Future.value();
  Future<void> setThemeMode(String value) =>
      {'light', 'dark', 'system'}.contains(value)
      ? _setting('themeMode', value)
      : Future.value();
  Future<void> setPlaybackPreferences(PlaybackPreferences value) {
    PlaybackPreferences.fromJson(value.toJson());
    return _setting(_key('playback'), jsonEncode(value.toJson()));
  }

  Future<void> setDownloadPreferences(DownloadPreferences value) {
    DownloadPreferences.fromJson(value.toJson());
    return _setting(_key('downloadPreferences'), jsonEncode(value.toJson()));
  }

  Future<void> toggleFavorite(Drama drama) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      final entries = Map.of(_favorites);
      final states = Map.of(_followStates);
      if (entries.containsKey(drama.id)) {
        entries.remove(drama.id);
        states.remove(drama.id);
      } else {
        if (entries.length >= 20000) throw StateError('追劇數量已達上限，請先整理追劇清單');
        entries[drama.id] = drama;
        states[drama.id] = FollowState.initial(drama, _history[drama.id]);
      }
      await _commit({
        _key('favorites'): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
        _key('followStates'): _encodeFollowStates(states),
      });
      _loadLibrary();
      _notify();
    });
  }

  String _encodeFollowStates(Map<String, FollowState> states) => jsonEncode({
    for (final entry in states.entries) entry.key: entry.value.toJson(),
  });

  Future<void> setFollowStatus(Drama drama, FollowStatus status) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(drama.source) || epoch != _epoch) return;
      if (!_favorites.containsKey(drama.id) && _favorites.length >= 20000) {
        throw StateError('追劇數量已達上限，請先整理追劇清單');
      }
      final current = _favorites[drama.id]?.merge(drama) ?? drama;
      final entries = Map.of(_favorites)..[drama.id] = current;
      final state =
          (_followStates[drama.id] ??
                  FollowState.initial(current, _history[drama.id]))
              .observe(current)
              .withStatus(status);
      final states = Map.of(_followStates)..[drama.id] = state;
      await _commit({
        _key('favorites'): jsonEncode(
          entries.values.map((entry) => entry.toJson()).toList(),
        ),
        _key('followStates'): _encodeFollowStates(states),
      });
      _loadLibrary();
      _notify();
    });
  }

  Future<void> markUpdatesRead(String id) {
    final epoch = _epoch;
    return _queue(() async {
      if (!isFavorite(id) || epoch != _epoch) return;
      final states = Map.of(_followStates)
        ..[id] = _followStates[id]!.markRead();
      await _commit({_key('followStates'): _encodeFollowStates(states)});
      _loadLibrary();
      _notify();
    });
  }

  Future<void> saveWatch(WatchEntry entry) {
    final epoch = _epoch;
    return _queue(() async {
      if (!allowsSource(entry.drama.source) || epoch != _epoch) return;
      final previous = _history[entry.drama.id]?.drama;
      final current = previous == null
          ? entry
          : WatchHistory.withDrama(entry, previous.merge(entry.drama));
      final entries = Map.of(_history)..[entry.drama.id] = current;
      final following = _followStates[entry.drama.id];
      final states = Map.of(_followStates);
      final favorites = Map.of(_favorites);
      if (following != null) {
        states[entry.drama.id] = following.afterPlayback(current);
        favorites[entry.drama.id] = favorites[entry.drama.id]!.merge(
          current.drama,
        );
      }
      await _commit({
        _key('history'): WatchHistory.encodeRecent(entries.values),
        if (following != null) ...{
          _key('followStates'): _encodeFollowStates(states),
          _key('favorites'): jsonEncode(
            favorites.values.map((entry) => entry.toJson()).toList(),
          ),
        },
      }, syncUrgent: false);
      _loadLibrary();
      _notify();
    });
  }

  WatchEntry? mediaWatched(String id) {
    if (!canDownload) return null;
    try {
      final data = jsonDecode(_string(_key('mediaHistory')) ?? '{}') as Map;
      final entry = data[id] == null
          ? null
          : WatchEntry.fromJson(Map<String, dynamic>.from(data[id] as Map));
      return entry != null && allowsSource(entry.drama.source) ? entry : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveMediaWatch(String id, WatchEntry entry) {
    final epoch = _epoch;
    return _queue(() async {
      if (!canDownload ||
          !allowsSource(entry.drama.source) ||
          epoch != _epoch) {
        return;
      }
      final data = jsonDecode(_string(_key('mediaHistory')) ?? '{}') as Map;
      data.remove(id);
      data[id] = entry.toJson();
      while (data.length > 300) {
        data.remove(data.keys.first);
      }
      await _commit({_key('mediaHistory'): jsonEncode(data)});
    });
  }

  Future<void> clearHistory() {
    final epoch = _epoch;
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      await _commit(
        {_key('history'): '[]'},
        clearSyncProgress: {..._history.keys, ...lanDocument.records.keys},
      );
      _loadLibrary();
      _notify();
    });
  }

  Future<void> removeHistory(String id) {
    final epoch = _epoch;
    return _queue(() async {
      if (watched(id) == null || epoch != _epoch) return;
      final entries = Map.of(_history)..remove(id);
      await _commit(
        {_key('history'): WatchHistory.encode(entries.values)},
        clearSyncProgress: {id},
      );
      _loadLibrary();
      _notify();
    });
  }

  Future<void> refreshDrama(Drama drama) => refreshDramas([drama]);

  Future<void> refreshDramas(Iterable<Drama> dramas) {
    final epoch = _epoch;
    final updates = dramas.toList();
    return _queue(() async {
      if (locked || epoch != _epoch) return;
      final changes = <String, Object>{};
      final favorites = Map.of(_favorites);
      final history = Map.of(_history);
      final states = Map.of(_followStates);
      for (final drama in updates) {
        if (!allowsSource(drama.source)) continue;
        final favorite = favorites[drama.id];
        if (favorite != null) {
          favorites[drama.id] = favorite.merge(drama);
          states[drama.id] = states[drama.id]!.observe(favorites[drama.id]!);
        }
        final watched = history[drama.id];
        if (watched != null) {
          history[drama.id] = WatchHistory.withDrama(
            watched,
            watched.drama.merge(drama),
          );
        }
      }
      final favoriteJson = jsonEncode(
        favorites.values.map((entry) => entry.toJson()).toList(),
      );
      final historyJson = WatchHistory.encode(history.values);
      final statesJson = _encodeFollowStates(states);
      if (favoriteJson !=
          jsonEncode(
            _favorites.values.map((entry) => entry.toJson()).toList(),
          )) {
        changes[_key('favorites')] = favoriteJson;
      }
      if (historyJson != WatchHistory.encode(_history.values)) {
        changes[_key('history')] = historyJson;
      }
      if (statesJson != _encodeFollowStates(_followStates)) {
        changes[_key('followStates')] = statesJson;
      }
      if (changes.isEmpty) return;
      await _commit(changes);
      _loadLibrary();
      _notify();
    });
  }

  void _requireAdmin() {
    if (locked || !profile.admin) throw StateError('僅管理員可以修改此設定');
  }

  Future<void> _checkPin(LocalProfile target, String pin) async {
    if (DateTime.now().isBefore(_retryAfter)) {
      throw StateError('密碼輸入過於頻繁，請稍後再試');
    }
    if (!await checkProfilePin(target, pin)) {
      _failures++;
      if (_failures >= 3) {
        _retryAfter = DateTime.now().add(
          Duration(seconds: (_failures * 2).clamp(0, 30)),
        );
      }
      throw StateError('密碼不正確');
    }
    _failures = 0;
  }

  Future<void> switchProfile(String id, {String pin = ''}) => _queue(() async {
    if (_configurationError != null) throw StateError('本機使用者設定損毀，請先還原');
    final target = _profiles.firstWhere((profile) => profile.id == id);
    await _checkPin(target, pin);
    await _commit({'activeProfile': id});
    _current = id;
    _locked = false;
    _loadLibrary();
    _epoch++;
    _notify();
  });
  void lock() {
    if (!profile.protected) return;
    _locked = true;
    _epoch++;
    _notify();
  }

  Future<void> saveProfile({
    String? id,
    required String name,
    required List<String> sources,
    required bool download,
    String? pin,
  }) => _queue(() async {
    _requireAdmin();
    final old = _profiles.where((profile) => profile.id == id).firstOrNull;
    final targetId = old?.id ?? randomProfileToken();
    final cleanName = name.trim();
    if (cleanName.isEmpty || cleanName.length > 40) {
      throw StateError('使用者名稱需為 1 至 40 個字元');
    }
    if (sources.any(
      (source) => !SourceSite.knownValues.any((site) => site.id == source),
    )) {
      throw StateError('站源無效');
    }
    if (targetId != 'default' &&
        !_profiles.firstWhere((profile) => profile.admin).protected) {
      throw StateError('請先為管理員設定密碼，再建立或修改其他使用者');
    }
    if (old == null && _profiles.length >= 20) {
      throw StateError('最多支援 20 位本機使用者');
    }
    var salt = old?.salt ?? '', hash = old?.pinHash ?? '';
    if (pin != null) {
      if (pin.isEmpty) {
        if (targetId == 'default' && _profiles.length > 1) {
          throw StateError('有其他使用者時不能移除管理員密碼');
        }
        salt = '';
        hash = '';
      } else {
        if (pin.length < 6 || pin.length > 128) {
          throw StateError('密碼需為 6 至 128 個字元');
        }
        salt = randomProfileToken();
        hash = await hashProfilePin(pin, salt);
      }
    }
    _requireAdmin();
    final updated = LocalProfile(
      id: targetId,
      name: cleanName,
      admin: targetId == 'default',
      sources: sources.toSet().toList(),
      download: download,
      salt: salt,
      pinHash: hash,
    );
    final profiles =
        [
          for (final profile in _profiles)
            if (profile.id != targetId) profile,
          updated,
        ]..sort(
          (a, b) => a.admin
              ? -1
              : b.admin
              ? 1
              : a.name.compareTo(b.name),
        );
    await _commit({
      'profiles': jsonEncode(
        profiles.map((profile) => profile.toJson()).toList(),
      ),
    });
    _profiles = profiles;
    _notify();
  });
  Future<void> deleteProfile(String id) => _queue(() async {
    _requireAdmin();
    if (id == 'default') throw StateError('無法刪除管理員');
    await transferJournal({'operation': 'profileClear', 'profile': id});
    for (final key in preferences.getKeys().where(
      (key) => key.startsWith('lan-season-v1:'),
    )) {
      try {
        if ((jsonDecode(key.substring(14)) as List).first == id) {
          if (!await preferences.remove(key)) throw StateError('舊傳輸資料清理失敗');
        }
      } on FormatException {
        continue;
      }
    }
    final profiles = _profiles.where((profile) => profile.id != id).toList();
    await _commit({
      'profiles': jsonEncode(
        profiles.map((profile) => profile.toJson()).toList(),
      ),
    }, remove: LocalSnapshot.libraryKeys.map((key) => _key(key, id)));
    _profiles = profiles;
    _notify();
  });

  Future<String> exportBackup() async {
    await _writes.catchError((Object _) {});
    _requireAdmin();
    final content = jsonEncode({
      'schema': 1,
      'app': 'zhenguojian',
      'transferRecovery': {
        'policy': 'revalidate-on-device',
        'pending': await transferJournal({'operation': 'summary'}),
      },
      'profiles': _profiles.map((profile) => profile.toJson()).toList(),
      'displayMode': displayMode,
      'themeMode': themeMode,
      'autoExport': autoExport,
      'exportPosters': exportPosters,
      'libraries': {
        for (final profile in _profiles)
          profile.id: {
            ..._backupFollowSync(profile.id),
            'history': readJsonList(_string(_key('history', profile.id))),
            'favorites': readJsonList(_string(_key('favorites', profile.id))),
            'followStates': jsonDecode(
              _string(_key('followStates', profile.id)) ?? '{}',
            ),
            'mediaHistory': jsonDecode(
              _string(_key('mediaHistory', profile.id)) ?? '{}',
            ),
            'source': _string(_key('source', profile.id)) ?? '',
            'visibleSources': _visibleSourceIDs(profile.id).toList(),
            'hideVip': _bool(_key('hideVip', profile.id)) ?? true,
            'playback': jsonDecode(
              _string(_key('playback', profile.id)) ?? '{}',
            ),
            'downloadPreferences': jsonDecode(
              _string(_key('downloadPreferences', profile.id)) ?? '{}',
            ),
            'catalogView': jsonDecode(
              _string(_key('catalogView', profile.id)) ?? '{}',
            ),
            'recentSearches': jsonDecode(
              _string(_key('recentSearches', profile.id)) ?? '[]',
            ),
          },
      },
    });
    if (utf8.encode(content).length > 8 * 1024 * 1024) {
      throw StateError('備份超過 8 MiB 儲存上限，請先整理記錄；尚未寫出備份檔案');
    }
    validateBackup(content);
    return content;
  }

  Map<String, dynamic> validateBackup(String content) {
    if (utf8.encode(content).length > 8 * 1024 * 1024) {
      throw const FormatException('備份檔案過大');
    }
    final data = jsonDecode(content) as Map<String, dynamic>;
    if (data['schema'] != 1 || data['app'] != 'zhenguojian') {
      throw const FormatException('不支持的备份格式');
    }
    final profiles = _readProfiles(data['profiles']);
    if (data.containsKey('themeMode') &&
        !{'light', 'dark', 'system'}.contains(data['themeMode'])) {
      throw const FormatException('備份主題設定無效');
    }
    final libraries = data['libraries'] as Map;
    for (final profile in profiles) {
      final library = libraries[profile.id] as Map;
      final history = library['history'] as List,
          favorites = library['favorites'] as List;
      final media = library['mediaHistory'] as Map? ?? {};
      if (media.length > 300 ||
          history.length > 300 ||
          favorites.length > 20000) {
        throw const FormatException('備份記錄過多');
      }
      for (final row in [...history, ...media.values]) {
        WatchEntry.fromJson(Map<String, dynamic>.from(row as Map));
      }
      for (final row in favorites) {
        Drama.fromJson(Map<String, dynamic>.from(row as Map));
      }
      final states = library['followStates'] as Map? ?? {};
      final favoriteIds = favorites.map((row) => (row as Map)['id']).toSet();
      _readBackupFollowSync(library);
      if (states.length > 20000 ||
          states.keys.any((id) => id is! String || !favoriteIds.contains(id))) {
        throw const FormatException('備份追劇狀態無效');
      }
      for (final row in states.values) {
        FollowState.fromJson(Map<String, dynamic>.from(row as Map));
      }
      if (library['hideVip'] is! bool || library['source'] is! String) {
        throw const FormatException('備份設定無效');
      }
      final visibleSources = library['visibleSources'];
      if (visibleSources != null &&
          (visibleSources is! List ||
              visibleSources.any(
                (id) =>
                    id is! String ||
                    !SourceSite.retiredIDs.contains(id) &&
                        (!SourceSite.knownValues.any((site) => site.id == id) ||
                            !profile.allows(id)),
              ))) {
        throw const FormatException('備份站源顯示設定無效');
      }
      PlaybackPreferences.fromJson(
        Map<String, dynamic>.from(library['playback'] as Map? ?? {}),
      );
      DownloadPreferences.fromJson(
        Map<String, dynamic>.from(library['downloadPreferences'] as Map? ?? {}),
      );
      CatalogView.fromJson(
        Map<String, dynamic>.from(library['catalogView'] as Map? ?? {}),
      );
      final searches = library['recentSearches'] as List? ?? [];
      if (searches.length > 20 ||
          searches.any(
            (value) => value is! String || value.runes.length > 80,
          )) {
        throw const FormatException('備份搜尋記錄無效');
      }
    }
    return data;
  }

  Future<void> _installBackup(
    Map<String, dynamic> data, {
    bool recovering = false,
  }) async {
    final profiles = _readProfiles(data['profiles']);
    final values = <String, Object>{
      'profiles': jsonEncode(
        profiles.map((profile) => profile.toJson()).toList(),
      ),
      'activeProfile': profiles.firstWhere((profile) => profile.admin).id,
      'displayMode':
          {'auto', 'television', 'standard'}.contains(data['displayMode'])
          ? data['displayMode'] as String
          : 'auto',
      'themeMode': data['themeMode'] as String? ?? themeMode,
      'autoExport': data['autoExport'] == true,
      'exportPosters': data['exportPosters'] == true,
    };
    final libraries = data['libraries'] as Map;
    for (final profile in profiles) {
      final library = libraries[profile.id] as Map;
      final syncRecords = _readBackupFollowSync(library);
      values.addAll({
        if (syncRecords != null)
          _key('lanRecords', profile.id): jsonEncode(
            LanDocument(replica: lanID(), records: syncRecords).toJson(),
          ),
        _key('history', profile.id): jsonEncode(library['history']),
        _key('favorites', profile.id): jsonEncode(library['favorites']),
        _key('followStates', profile.id): jsonEncode(
          library['followStates'] ?? {},
        ),
        _key('mediaHistory', profile.id): jsonEncode(
          library['mediaHistory'] ?? {},
        ),
        _key('source', profile.id): library['source'] as String,
        _key('visibleSources', profile.id): jsonEncode(
          library['visibleSources'] ??
              SourceSite.values
                  .where((site) => profile.allows(site.id))
                  .map((site) => site.id)
                  .toList(),
        ),
        _key('hideVip', profile.id): library['hideVip'] as bool,
        _key('playback', profile.id): jsonEncode(library['playback'] ?? {}),
        _key('downloadPreferences', profile.id): jsonEncode(
          library['downloadPreferences'] ?? {},
        ),
        _key('catalogView', profile.id): jsonEncode(
          library['catalogView'] ?? {},
        ),
        _key('recentSearches', profile.id): jsonEncode(
          library['recentSearches'] ?? [],
        ),
      });
    }
    if (recovering && rebuildDatabase != null) {
      final rebuilt = await rebuildDatabase!(values);
      final previous = _database;
      _database = rebuilt;
      _snapshot = LocalSnapshot.fromValues(preferences, rebuilt, values);
      try {
        await previous?.close();
      } catch (_) {}
    } else {
      await _commit(values, replace: true);
    }
    _pendingSave = null;
    saveFailure = null;
    _profiles = profiles;
    _current = profiles.firstWhere((profile) => profile.admin).id;
    _configurationError = null;
    _locked = profile.protected;
    _loadLibrary();
    _epoch++;
    _notify();
  }

  Future<void> importBackup(String content) => _queue(() async {
    _requireAdmin();
    await _installBackup(validateBackup(content));
  });

  Future<void> recoverBackup(String content, {required String pin}) =>
      _queue(() async {
        if (_configurationError == null) throw StateError('請從設定中還原備份');
        final data = validateBackup(content);
        LocalProfile? originalAdmin;
        try {
          final values = _snapshot?.values;
          final records =
              jsonDecode(
                    (values?['profiles'] as String?) ??
                        preferences.getString('profiles') ??
                        '[]',
                  )
                  as List;
          for (final row in records) {
            if (row is Map && row['admin'] == true) {
              originalAdmin = LocalProfile.fromJson(
                Map<String, dynamic>.from(row),
              );
            }
          }
        } catch (_) {}
        final backupAdmin = _readProfiles(
          data['profiles'],
        ).firstWhere((profile) => profile.admin);
        final verifier = originalAdmin?.protected == true
            ? originalAdmin!
            : backupAdmin;
        if (!verifier.protected) throw StateError('無法驗證管理員身分，請使用包含管理員密碼的備份還原');
        await _checkPin(verifier, pin);
        _snapshot ??= LocalSnapshot.empty(preferences, _database);
        await _installBackup(data, recovering: true);
      });

  String exportRecoveryData() {
    if (_configurationError == null) throw StateError('請從設定中匯出備份');
    final snapshotValues = _snapshot?.values ?? const <String, Object>{};
    return jsonEncode({
      'app': 'zhenguojian',
      'recovery': true,
      'rawSnapshots': {
        for (final key in preferences.getKeys())
          if (key.startsWith('localSnapshot.')) key: preferences.get(key),
      },
      'values': {
        ...snapshotValues,
        for (final key in preferences.getKeys())
          if (LocalSnapshot.owns(key) && !snapshotValues.containsKey(key))
            key: preferences.get(key),
      },
    });
  }

  Future<void> reload() => _queue(() async {
    final previousProfiles = _configurationError == null
        ? _string('profiles')
        : null;
    final previousId = _current;
    final previousLocked = locked;
    await preferences.reload();
    if (_database case final database?) {
      _snapshot = LocalSnapshot.fromValues(
        preferences,
        database,
        await database.readValues(),
      );
    } else {
      _snapshot = LocalSnapshot(preferences);
    }
    _initialize();
    if (_configurationError == null &&
        previousProfiles == _string('profiles') &&
        previousId == _current) {
      _locked = previousLocked;
    } else {
      _epoch++;
    }
    _notify();
  });

  Future<void> _queue(Future<void> Function() action) {
    _writes = _writes.catchError((Object _) {}).then((_) async {
      await ready;
      if (_configurationError == null) await _retryPendingSave();
      await action();
      if (_pendingSave == null && saveFailure != null) {
        throw StateError(saveFailure!);
      }
    });
    return _writes;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _closing =
        Future.wait([
          ready.catchError((Object _) {}),
          _writes.catchError((Object _) {}),
        ]).then((_) async {
          await _database?.close();
          await _memoryJournal?.close();
        });
    unawaited(_closing!.catchError((Object _) {}));
    super.dispose();
  }

  Future<void> flush() async {
    await _queue(() async {
      if (saveFailure != null) throw StateError(saveFailure!);
    });
  }
}
