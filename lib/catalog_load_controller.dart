import 'catalog_browser.dart';
import 'core_bridge.dart';
import 'models.dart';

class CatalogLoadController {
  CatalogLoadController(this.browser);

  final CatalogBrowser browser;
  int _generation = 0;
  List<Drama> _items = [];
  int _revision = 0;
  int get revision => _revision;
  bool _loading = true;
  bool _loadingMore = false;
  bool _hasMore = true;
  bool _failedMore = false;
  String _submittedQuery = '';
  String? _error;
  List<String> _pendingSources = [];
  Map<String, String> _failedSources = {};
  List<String> get pendingSources => _pendingSources;
  Map<String, String> get failedSources => _failedSources;

  List<Drama> get items => _items;
  bool get loading => _loading;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  bool get failedMore => _failedMore;
  String get submittedQuery => _submittedQuery;
  String? get error => _error;

  void clearQuery() => _submittedQuery = '';

  void reset({bool clearSearch = false, bool? loading}) {
    _pendingSources = [];
    _failedSources = {};
    _items = [];
    _revision++;
    _hasMore = true;
    _error = null;
    _failedMore = false;
    if (clearSearch) clearQuery();
    if (loading != null) _loading = loading;
  }

  void reportCacheFailure(Object error) {
    _error = '更新後讀取快取失敗：$error';
  }

  void updateDramas(Map<String, Drama> updates) {
    browser.updateDramas(updates.values);
    _items = [
      for (final item in _items)
        updates[item.id] == null ? item : item.merge(updates[item.id]!),
    ];
    _revision++;
  }

  Future<void> cancel() {
    _generation++;
    _loading = _loadingMore = false;
    _pendingSources = [];
    return browser.cancel();
  }

  Future<void> load(
    SourceGroup group, {
    required String category,
    required String query,
    required void Function() onChanged,
    required void Function(List<Drama>) onItems,
    bool more = false,
    bool useCache = false,
    bool force = false,
    bool cacheOnly = false,
    bool retryFailed = false,
  }) async {
    if (more && (_loading || _loadingMore || !_hasMore)) return;
    final generation = ++_generation;
    _error = null;
    _pendingSources = [];
    if (!retryFailed) _failedSources = {};
    _failedMore = false;
    _loadingMore = more;
    if (!more) {
      _loading = true;
      if (query != _submittedQuery) {
        _items = [];
        _revision++;
      }
    }
    onChanged();

    void accept(CatalogPage result, {bool cached = false}) {
      if (generation != _generation) return;
      _items = List.unmodifiable(result.items);
      _revision++;
      _hasMore = result.hasMore;
      _submittedQuery = query;
      _pendingSources = result.pendingSources;
      _failedSources = result.failedSources;
      _loading = !more && cached && !result.fresh;
      _loadingMore = more && cached;
      _failedMore = more && result.failedSources.isNotEmpty;
      _error = result.warning.isEmpty ? null : result.warning;
      onChanged();
      onItems(result.items);
    }

    try {
      final result = await browser.load(
        group,
        category: category,
        query: query,
        more: more,
        useCache: useCache,
        force: force,
        cacheOnly: cacheOnly,
        retryFailed: retryFailed,
        onCached: (result) => accept(result, cached: true),
      );
      accept(result);
    } catch (error) {
      if (generation != _generation) return;
      _loading = _loadingMore = false;
      _pendingSources = [];
      _error = error.toString();
      _failedMore = more;
      onChanged();
    }
  }
}
