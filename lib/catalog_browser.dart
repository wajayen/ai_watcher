import 'dart:async';
import 'dart:collection';
import 'dart:math';

import 'app_failure.dart';
import 'catalog_repository.dart';
import 'models.dart';

String categoryName(String name) {
  final compact = name.trim().replaceAll(RegExp(r'\s+'), '');
  return switch (compact) {
    'AI成人短剧' || 'AI短剧' || 'AI短劇' => 'AI 短劇',
    'AI成人漫剧' || 'AI漫剧' || 'AI漫劇' => 'AI 漫劇',
    'AI换脸' || 'AI換臉' => 'AI 換臉',
    'AI魔改' => 'AI 魔改',
    'AI剧' || 'AI劇' => 'AI 劇',
    '真人剧' || '真人劇' => '真人劇',
    '漫剧' || '漫劇' => '漫劇',
    '短剧' || '短劇' => '短劇',
    '' => '未分類',
    _ => name.trim(),
  };
}

String categoryKey(String name) {
  final compact = name.trim().replaceAll(RegExp(r'\s+'), '').toLowerCase();
  return switch (compact) {
    'ai成人短剧' || 'ai短剧' || 'ai短劇' => 'ai-short-drama',
    'ai成人漫剧' || 'ai漫剧' || 'ai漫劇' => 'ai-comic-drama',
    'ai换脸' || 'ai換臉' => 'ai-face-swap',
    'ai魔改' => 'ai-remix',
    'ai剧' || 'ai劇' => 'ai-drama',
    '真人剧' || '真人劇' => 'live-action-drama',
    '漫剧' || '漫劇' => 'comic-drama',
    '短剧' || '短劇' => 'short-drama',
    '' => 'uncategorized',
    _ => compact,
  };
}

class _CatalogChoice {
  _CatalogChoice(this.category);
  final CatalogCategory category;
  final requests = <String, String>{};
}

class _CatalogEntry {
  List<Drama> items = [];
  int page = 0;
  int nextPage = 1;
  bool hasMore = true;
  bool fresh = false;
}

class _CatalogSession {
  final entries = <String, _CatalogEntry>{};
  final failures = <String, String>{};
  final failedPages = <String, int>{};
  final order = <String>[];
  int generation = 0;
  int inFlight = 0;
  DateTime touched = DateTime.now();
  int get itemCount =>
      entries.values.fold(0, (sum, entry) => sum + entry.items.length);
}

class CatalogBrowser {
  CatalogBrowser(
    this.repository, {
    this.maxSessions = 12,
    this.maxCachedItems = 6000,
    this.maxLibraryItemsPerSource = 1000,
    this.idleLifetime = const Duration(minutes: 20),
  }) : assert(maxSessions > 0),
       assert(maxCachedItems > 0),
       assert(maxLibraryItemsPerSource > 0),
       assert(idleLifetime > Duration.zero);
  final CatalogRepository repository;
  final int maxSessions, maxCachedItems, maxLibraryItemsPerSource;
  final Duration idleLifetime;
  final _menus = <String, List<CatalogCategory>>{};
  final _library = <String, Map<String, Drama>>{};
  final _sessions = <String, _CatalogSession>{};
  String? _activeKey;
  bool _closed = false;
  final _reader = Object();
  (String, String, String, bool, bool, bool, bool, bool)? _lastLoad;
  int _generation = 0;
  int _categoryGeneration = 0;

  Future<void> cancel() {
    _generation++;
    for (final session in _sessions.values) {
      session.generation++;
    }
    _prune();
    _lastLoad = null;
    return repository.cancelCatalogFor(_reader);
  }

  void dispose() {
    _closed = true;
    unawaited(repository.cancelCatalogFor(_reader));
    _generation++;
    _categoryGeneration++;
    for (final session in _sessions.values) {
      session.generation++;
    }
    _sessions.clear();
    _library.clear();
    _menus.clear();
  }

  void _prune() {
    final cutoff = DateTime.now().subtract(idleLifetime);
    var count = _sessions.values.fold<int>(
      0,
      (sum, session) => sum + session.itemCount,
    );
    for (final key in _sessions.keys.toList()) {
      final session = _sessions[key]!;
      if (key == _activeKey || session.inFlight > 0) continue;
      if (session.touched.isBefore(cutoff) ||
          _sessions.length > maxSessions ||
          count > maxCachedItems) {
        count -= session.itemCount;
        _sessions.remove(key);
      }
    }
    final protected = <String>{
      for (final entry in _sessions.entries)
        if (entry.key == _activeKey || entry.value.inFlight > 0)
          for (final page in entry.value.entries.values)
            for (final drama in page.items) drama.id,
    };
    for (final library in _library.values) {
      for (final id in library.keys.toList()) {
        if (library.length <= maxLibraryItemsPerSource) break;
        if (!protected.contains(id)) library.remove(id);
      }
    }
  }

  void _remember(String source, Iterable<Drama> items) {
    if (_closed) return;
    final library = _library.putIfAbsent(source, () => {});
    for (final drama in items) {
      if (drama.source == source) {
        final previous = library.remove(drama.id);
        library[drama.id] = previous?.merge(drama) ?? drama;
      }
    }
    _prune();
  }

  void updateDrama(Drama drama) {
    updateDramas([drama]);
  }

  void updateDramas(Iterable<Drama> dramas) {
    final updates = {for (final drama in dramas) drama.id: drama};
    for (final drama in updates.values) {
      final library = _library[drama.source];
      if (library?.containsKey(drama.id) == true) {
        library![drama.id] = library[drama.id]!.merge(drama);
      }
    }
    for (final session in _sessions.values) {
      for (final entry in session.entries.values) {
        entry.items = [
          for (final item in entry.items)
            updates[item.id] == null ? item : item.merge(updates[item.id]!),
        ];
      }
    }
  }

  Future<void> _each<T>(List<T> entries, Future<void> Function(T) visit) async {
    var index = 0;
    Future<void> worker() async {
      while (index < entries.length) {
        final entry = entries[index++];
        await visit(entry);
      }
    }

    await Future.wait(List.generate(min(2, entries.length), (_) => worker()));
  }

  Future<String?> loadCategories(
    SourceGroup group, {
    bool force = false,
    bool cacheOnly = false,
  }) async {
    if (_closed) return null;
    final generation = ++_categoryGeneration;
    final cachedItems = <String, List<Drama>>{};
    final menus = <String, List<CatalogCategory>>{};
    final failures = <String>[];
    await _each(group.sources, (source) async {
      if (generation != _categoryGeneration) return;
      try {
        final cached = await repository.cached(source.id);
        cachedItems[source.id] = cached.items;
      } catch (_) {}
      if (cacheOnly || generation != _categoryGeneration) return;
      if (!repository.supportsCategories(source.id)) return;
      try {
        menus[source.id] = await repository.categories(source.id, force: force);
      } catch (_) {
        failures.add(source.groupName);
      }
    });
    if (generation != _categoryGeneration) return null;
    cachedItems.forEach(_remember);
    _menus.addAll(menus);
    return failures.isEmpty ? null : '部分分類暫未載入，點選重試';
  }

  List<_CatalogChoice> _choices(SourceGroup group) {
    final choices = <String, _CatalogChoice>{};
    for (final source in group.sources) {
      for (final category in _menus[source.id] ?? const <CatalogCategory>[]) {
        if (category.id.isEmpty) continue;
        final key = categoryKey(category.name);
        final name = categoryName(category.name);
        final choice = choices.putIfAbsent(
          key,
          () => _CatalogChoice(CatalogCategory('category:$key', name)),
        );
        choice.requests[source.id] = category.id;
      }
    }
    final localSources = group.sources;
    final names = <String, String>{};
    for (final source in localSources) {
      for (final item in _library[source.id]?.values ?? const <Drama>[]) {
        names.putIfAbsent(
          categoryKey(item.category),
          () => categoryName(item.category),
        );
      }
    }
    final sortedNames = names.entries.toList()
      ..sort((first, second) => first.key.compareTo(second.key));
    for (final entry in sortedNames) {
      final key = entry.key;
      choices.putIfAbsent(
        key,
        () => _CatalogChoice(
          CatalogCategory('local:$key', entry.value, local: true),
        ),
      );
    }
    return choices.values.toList();
  }

  List<CatalogCategory> categories(SourceGroup group) => [
    CatalogCategory.all,
    for (final choice in _choices(group)) choice.category,
  ];

  _CatalogChoice? _choice(SourceGroup group, String category) => _choices(
    group,
  ).where((choice) => choice.category.id == category).firstOrNull;

  Future<CatalogPage> load(
    SourceGroup group, {
    String category = '',
    String query = '',
    bool more = false,
    bool force = false,
    bool useCache = false,
    bool cacheOnly = false,
    bool retryFailed = false,
    void Function(CatalogPage)? onCached,
  }) async {
    if (_closed) throw AppFailure('瀏覽器已關閉');
    if (cacheOnly && (more || force || query.trim().isNotEmpty)) {
      throw AppFailure('快取讀取不能同時搜尋或載入下一頁');
    }
    final request = ++_generation;
    for (final session in _sessions.values) {
      session.generation++;
    }
    final loadKey = (
      group.sources.map((site) => site.id).join(','),
      category,
      query,
      more,
      force,
      useCache,
      cacheOnly,
      retryFailed,
    );
    final changed = _lastLoad != loadKey;
    _lastLoad = loadKey;
    if (changed) await repository.cancelCatalogFor(_reader);
    if (request != _generation) throw AppFailure('已取消載入');
    final choice = query.isEmpty ? _choice(group, category) : null;
    final requests = choice != null && !choice.category.local
        ? choice.requests
        : {for (final source in group.sources) source.id: ''};
    final key =
        '${group.sources.map((s) => s.id).join(',')}|'
        '${choice?.category.local == false ? category : ''}|$query';
    final session = _sessions.remove(key) ?? _CatalogSession();
    session.touched = DateTime.now();
    _sessions[key] = session;
    _activeKey = key;
    session.inFlight++;
    _prune();
    try {
      final generation = ++session.generation;
      final failures = session.failures;
      final previews = <String, List<Drama>>{};
      final sourceOrder = requests.keys.toList();
      final pendingSources = <String>{};
      if (!more && !retryFailed) session.order.clear();
      for (final source in sourceOrder) {
        session.entries.putIfAbsent(source, _CatalogEntry.new);
      }

      CatalogPage snapshot({bool pending = false}) {
        final rows = sourceOrder
            .map((source) => previews[source] ?? session.entries[source]!.items)
            .toList();
        final items = <String, Drama>{};
        final count = rows.fold<int>(0, (count, row) => max(count, row.length));
        for (var index = 0; index < count; index++) {
          for (final row in rows) {
            if (index < row.length) items[row[index].id] = row[index];
          }
        }
        if (choice?.category.local == true) {
          for (final source in group.sources) {
            for (final item in _library[source.id]?.values ?? const <Drama>[]) {
              if (categoryKey(item.category) ==
                  choice!.category.id.substring('local:'.length)) {
                items.putIfAbsent(item.id, () => item);
              }
            }
          }
        }
        final knownOrder = session.order.toSet();
        for (final id in items.keys) {
          if (knownOrder.add(id)) session.order.add(id);
        }
        return CatalogPage(
          [
            for (final id in session.order)
              if (items.containsKey(id)) items[id]!,
          ],
          hasMore: sourceOrder.any(
            (source) =>
                !failures.containsKey(source) &&
                session.entries[source]!.hasMore,
          ),
          page: sourceOrder.fold<int>(
            1,
            (page, source) => max(page, session.entries[source]!.page),
          ),
          fresh:
              !pending &&
              sourceOrder.every((source) => session.entries[source]!.fresh),
          warning: failures.entries
              .map(
                (entry) =>
                    '${SourceSite.byId(entry.key).entryName}：${entry.value}',
              )
              .join('；'),
          pendingSources: List.unmodifiable(pendingSources),
          failedSources: Map.unmodifiable(failures),
        );
      }

      if ((useCache || cacheOnly) &&
          !force &&
          !more &&
          !retryFailed &&
          query.isEmpty) {
        await _each(sourceOrder, (source) async {
          try {
            final cached = await repository.cached(
              source,
              category: requests[source]!,
            );
            if (generation != session.generation || cached.items.isEmpty) {
              return;
            }
            final entry = session.entries[source]!;
            entry.items = cached.items;
            entry.page = cached.page;
            entry.nextPage = cached.page + 1;
            entry.hasMore = cached.hasMore || cached.warning.isNotEmpty;
            entry.fresh = cached.fresh && cached.warning.isEmpty;
            if (cached.warning.isNotEmpty) {
              failures[source] = cached.warning;
              session.failedPages[source] = 1;
            } else {
              failures.remove(source);
              session.failedPages.remove(source);
            }
            _remember(source, cached.items);
          } catch (error) {
            if (cacheOnly) failures[source] = error.toString();
          }
        });
        if (generation != session.generation) return snapshot();
        final cached = snapshot();
        if (cached.items.isNotEmpty) onCached?.call(cached);
        if (cacheOnly) return cached;
        if (cached.fresh && cached.items.isNotEmpty) return cached;
      }

      final targets = sourceOrder.where((source) {
        if (retryFailed) return failures.containsKey(source);
        if (more) {
          return !failures.containsKey(source) &&
              session.entries[source]!.hasMore;
        }
        return !(useCache && !force && session.entries[source]!.fresh);
      }).toList();
      pendingSources.addAll(targets);
      if (targets.isNotEmpty) onCached?.call(snapshot(pending: true));
      await _each(targets, (source) async {
        if (generation != session.generation) return;
        final entry = session.entries[source]!;
        final page = retryFailed
            ? session.failedPages[source] ?? 1
            : more
            ? entry.nextPage
            : 1;
        final append = more || (retryFailed && page > 1);
        final progressive =
            !more &&
            query.isEmpty &&
            onCached != null &&
            SourceSite.byId(source).groupId == 'movie';
        var finished = false;
        var polling = false;
        final previewTimer = progressive && entry.items.isEmpty
            ? Timer.periodic(const Duration(milliseconds: 250), (_) async {
                if (polling || finished || generation != session.generation) {
                  return;
                }
                polling = true;
                try {
                  final preview = await repository.previewFor(
                    _reader,
                    source,
                    category: requests[source]!,
                  );
                  if (!finished &&
                      generation == session.generation &&
                      preview.length > (previews[source]?.length ?? 0)) {
                    previews[source] = preview;
                    onCached(snapshot(pending: true));
                  }
                } catch (_) {
                } finally {
                  polling = false;
                }
              })
            : null;
        try {
          final result = await repository.catalogFor(
            _reader,
            source,
            category: requests[source]!,
            query: query,
            page: page,
            force: force,
          );
          if (generation != session.generation) return;
          previews.remove(source);
          final previousIds = append
              ? entry.items.map((item) => item.id).toSet()
              : const <String>{};
          final advanced =
              !append ||
              result.page > page ||
              result.items.any((item) => !previousIds.contains(item.id));
          final items = <String, Drama>{
            if (append)
              for (final item in entry.items) item.id: item,
            for (final item in result.items) item.id: item,
          };
          entry.items = items.values.toList();
          entry.page = result.page;
          entry.nextPage = result.warning.isEmpty ? result.page + 1 : page;
          entry.hasMore =
              (query.isEmpty
                  ? repository.sourceCapabilities(source).catalogPaged
                  : repository.sourceSearch(source).paged) &&
              ((result.hasMore && advanced) || result.warning.isNotEmpty);
          entry.fresh = result.fresh && result.warning.isEmpty;
          if (query.isEmpty) _remember(source, result.items);
          if (result.warning.isNotEmpty) {
            failures[source] = result.warning;
            session.failedPages[source] = page;
          } else {
            failures.remove(source);
            session.failedPages.remove(source);
          }
        } catch (error) {
          if (generation != session.generation) return;
          final preview = previews.remove(source);
          if (preview != null) entry.items = preview;
          entry.nextPage = page;
          entry.hasMore = query.isEmpty
              ? repository.sourceCapabilities(source).catalogPaged
              : repository.sourceSearch(source).paged;
          entry.fresh = false;
          failures[source] = error.toString();
          session.failedPages[source] = page;
        } finally {
          finished = true;
          previewTimer?.cancel();
          pendingSources.remove(source);
          if (generation == session.generation && !_closed) {
            onCached?.call(snapshot(pending: pendingSources.isNotEmpty));
          }
        }
      });
      if (generation != session.generation) return snapshot();
      final result = snapshot();
      final currentIDs = result.items.map((item) => item.id).toSet();
      session.order.removeWhere((id) => !currentIDs.contains(id));
      if (result.items.isEmpty && failures.isNotEmpty) {
        throw AppFailure(result.warning);
      }
      return result;
    } finally {
      session.inFlight--;
      _prune();
    }
  }
}
