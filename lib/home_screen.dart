import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_layout.dart';
import 'app_bottom_navigation.dart';
import 'core_bridge.dart';
import 'catalog_filters.dart';
import 'catalog_browser.dart';
import 'catalog_load_controller.dart';
import 'catalog_sort.dart';
import 'catalog_derived_cache.dart';
import 'catalog_sort_sheet.dart';
import 'recommendations_screen.dart';
import 'rankings_screen.dart';
import 'detail_screen.dart';
import 'downloads_screen.dart';
import 'local_store.dart';
import 'lan_screen.dart';
import 'aggregate_search.dart';
import 'models.dart';
import 'remote_widgets.dart';
import 'widgets.dart';
import 'vip_icon.dart';
import 'settings_screen.dart';
import 'profiles_screen.dart';
import 'search_input.dart';
import 'sources_screen.dart';
import 'batch_download_screen.dart';
import 'batch_downloads.dart';
import 'drama_actions.dart';
import 'library_updater.dart';
import 'movie_stream.dart';
import 'saved_library.dart';

part 'home_catalog_view.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.repository, required this.store});
  final AppRepository repository;
  final LocalStore store;
  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  double _railWidth = 160;
  void _hideUpdateNotice() => setState(() => _updateNotice = false);
  static const _recommendationCategory = 'app:recommendations';
  final _search = TextEditingController();
  bool _batchDownloading = false;
  final _scroll = ScrollController();
  Timer? _debounce;
  late SourceSite _source;
  bool _allSources = false;
  int _tab = 0;
  final _categorySelections = <String, String>{};
  late final CatalogBrowser _browser;
  late final CatalogLoadController _catalogLoader;
  final _derivedCatalog = CatalogDerivedCache();

  List<Drama> get _items => _catalogLoader.items;
  bool get _loading => _catalogLoader.loading;
  bool get _loadingMore => _catalogLoader.loadingMore;
  bool get _hasMore => _catalogLoader.hasMore;
  bool get _failedMore => _catalogLoader.failedMore;
  String get _submittedQuery => _catalogLoader.submittedQuery;
  String? get _error => _catalogLoader.error;

  bool _searchVisible = false;
  bool _categoriesLoading = false;
  String? _categoriesError;
  int _categoryGeneration = 0;
  late final LibraryUpdater _updater;
  final _changedSources = <String>{};
  final _selectedDramas = <String, Drama>{};
  Timer? _cacheRefreshTimer;
  bool _refreshingUpdatedCache = false;
  bool _updateNotice = false;
  bool _selectionMode = false;
  bool _showRecommendations = false;

  List<SourceGroup> get _sourceGroups {
    final sources = widget.store.visibleSources;
    final groups = SourceGroup.fromSources(sources);
    return [
      if (groups.length > 1) SourceGroup('all', '全部站源', sources),
      ...groups,
    ];
  }

  SourceGroup get _group =>
      _sourceGroups
          .where((group) => group.id == (_allSources ? 'all' : _source.groupId))
          .firstOrNull ??
      _sourceGroups.where((group) => group.id != 'all').firstOrNull ??
      const SourceGroup('empty', '沒有可瀏覽的站源', []);
  bool get _onlineSearch => _group.sources.any(
    (source) => widget.repository.sourceSearch(source.id).online,
  );
  bool get _searchSuggestions => _group.sources.any(
    (source) => widget.repository.sourceSearch(source.id).suggestions,
  );
  String get _searchHint {
    final online = _group.sources
        .where((source) => widget.repository.sourceSearch(source.id).online)
        .toList();
    if (online.isEmpty) {
      return '篩選已載入目錄';
    }
    final names = online.map((source) => source.name).join('、');
    return online.length == _group.sources.length
        ? '搜尋 $names 站內內容'
        : '搜尋 $names 站內及其他站源快取';
  }

  String get _category => _categorySelections[_group.id] ?? '';
  List<CatalogCategory> get _categories => _browser.categories(_group);
  String get _displayCategory =>
      _showRecommendations ? _recommendationCategory : _category;
  List<CatalogCategory> get _displayCategories => [
    CatalogCategory.all,
    if (_group.id == 'hongguo')
      const CatalogCategory(_recommendationCategory, '推荐'),
    ..._categories.where((entry) => entry.id.isNotEmpty),
  ];

  Future<void> _loadCategories({
    bool force = false,
    bool cacheOnly = false,
  }) async {
    if (cacheOnly && _categoriesLoading) return;
    final generation = ++_categoryGeneration;
    final group = _group;
    if (!cacheOnly) {
      setState(() {
        _categoriesLoading = true;
        _categoriesError = null;
      });
    }
    final error = await _browser.loadCategories(
      group,
      force: force,
      cacheOnly: cacheOnly,
    );
    if (!mounted || generation != _categoryGeneration) {
      return;
    }
    setState(() {
      _categoriesLoading = false;
      if (!cacheOnly && group.id == _group.id) _categoriesError = error;
    });
    if (!cacheOnly &&
        error == null &&
        group.id == _group.id &&
        !_showRecommendations &&
        _category.isNotEmpty &&
        !_categories.any((entry) => entry.id == _category)) {
      _changeCategory('');
    }
  }

  Future<void> _refreshCatalog() async {
    if (widget.repository.supportsSourceManagement) {
      if (_group.sources.any((source) => _updater.busy(source.id))) return;
      _pauseCatalog();
      setState(() => _updateNotice = true);
      await _updater.update(_group.sources);
      return;
    }
    await _loadCategories(force: true);
    if (mounted) await _load(force: true);
  }

  void _updateChanged() {
    if (mounted) setState(() {});
  }

  void _catalogUpdated(String source) {
    if (!mounted) return;
    _changedSources.add(source);
    _cacheRefreshTimer?.cancel();
    _cacheRefreshTimer = Timer(const Duration(milliseconds: 100), () {
      unawaited(_reloadUpdatedCache());
    });
  }

  Future<void> _reloadUpdatedCache() async {
    if (_refreshingUpdatedCache) return;
    _refreshingUpdatedCache = true;
    final epoch = widget.store.profileEpoch;
    try {
      while (mounted &&
          _changedSources.isNotEmpty &&
          epoch == widget.store.profileEpoch) {
        final sources = Set.of(_changedSources);
        _changedSources.clear();
        final updates = <String, Drama>{};
        for (final source in sources) {
          if (!widget.store.allowsSource(source)) continue;
          try {
            final cached = await widget.repository.cached(source);
            for (final drama in cached.items) {
              if (widget.store.allowsSource(drama.source)) {
                updates[drama.id] = drama;
              }
            }
          } catch (error) {
            if (mounted && epoch == widget.store.profileEpoch) {
              setState(() => _catalogLoader.reportCacheFailure(error));
            }
          }
        }
        if (!mounted || epoch != widget.store.profileEpoch) return;
        setState(() {
          _catalogLoader.updateDramas(updates);
          for (final id in _selectedDramas.keys.toList()) {
            if (updates[id] != null) {
              _selectedDramas[id] = _selectedDramas[id]!.merge(updates[id]!);
            }
          }
        });
        await saveUserChange(
          context,
          () => widget.store.refreshDramas(updates.values),
        );
        if (!mounted || epoch != widget.store.profileEpoch) return;
        if (_group.sources.any((source) => sources.contains(source.id))) {
          final reloadDramas =
              !_loading &&
              !_loadingMore &&
              (!_onlineSearch || _search.text.trim().isEmpty);
          await Future.wait<void>([
            _loadCategories(cacheOnly: true),
            if (reloadDramas) _load(cacheOnly: true),
          ]);
        }
      }
    } finally {
      _refreshingUpdatedCache = false;
    }
  }

  void _changeGroup(SourceGroup group) {
    if (_group.id != group.id) {
      _changeSource(group.sources.first, allSources: group.id == 'all');
    }
  }

  void _changeCategory(String category) {
    if (category == _recommendationCategory && _group.id == 'hongguo') {
      if (_showRecommendations) return;
      _pauseCatalog();
      setState(() {
        _showRecommendations = true;
        _selectionMode = false;
        _selectedDramas.clear();
        _search.clear();
        _searchVisible = false;
        _catalogLoader.clearQuery();
      });
      return;
    }
    if (_category == category && !_showRecommendations) return;
    _debounce?.cancel();
    setState(() {
      _showRecommendations = false;
      _selectionMode = false;
      _selectedDramas.clear();
      _categorySelections[_group.id] = category;
      if (_onlineSearch) {
        _search.clear();
        _catalogLoader.clearQuery();
      }
      _catalogLoader.reset();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
    _load(useCache: true);
  }

  void _swipeCategory(DragEndDetails details) {
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 240) return;
    final categories = _displayCategories;
    final index = categories.indexWhere(
      (entry) => entry.id == _displayCategory,
    );
    final next = index + (velocity < 0 ? 1 : -1);
    if (next >= 0 && next < categories.length) {
      _changeCategory(categories[next].id);
    }
  }

  void _toggleSearch() {
    if (AppLayout.isTelevision(context)) {
      _televisionSearch();
      return;
    }
    if (_showRecommendations) _changeCategory('');
    final hadQuery = _search.text.isNotEmpty;
    setState(() {
      _searchVisible = !_searchVisible;
      if (!_searchVisible) _search.clear();
    });
    if (!_searchVisible && hadQuery) _searchChanged('');
  }

  void _openRankings() {
    _pauseCatalog();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => RankingsScreen(
          repository: widget.repository,
          store: widget.store,
          initialGroup: _group.id,
        ),
      ),
    );
  }

  Future<void> _manageSources({String? initialSource}) async {
    _pauseCatalog();
    final selected = await Navigator.push<SourceSite>(
      context,
      MaterialPageRoute<SourceSite>(
        builder: (_) => SourcesScreen(
          allowSwitch: true,
          repository: widget.repository,
          store: widget.store,
          initialSource: initialSource ?? _source.id,
        ),
      ),
    );
    if (!mounted) return;
    if (selected != null &&
        widget.store.visibleSources.any((s) => s.id == selected.id) &&
        (selected.id != _source.id || _allSources)) {
      _changeSource(selected);
      return;
    }
    await _refreshVisibleSources();
  }

  Widget _emptySourcesPanel() {
    final sources = widget.store.sources;
    if (sources.isEmpty) {
      return const StatusPanel(title: '目前沒有可用站源', message: '請聯絡管理員為目前使用者開放站源。');
    }
    final selected = widget.store.visibleSourceIDs;
    final paused = sources
        .where(
          (source) => selected.contains(source.id) && !source.catalogEnabled,
        )
        .toList();
    return StatusPanel(
      title: paused.isEmpty ? '沒有已勾選的站源' : '已勾選的站源暫停瀏覽',
      message: paused.isEmpty
          ? '請在站源管理勾選要瀏覽的站源。'
          : paused
                .map((source) => '${source.name}　${source.catalogPausedReason}')
                .join('\n'),
      action: '站源管理',
      onRetry: () =>
          unawaited(_manageSources(initialSource: paused.firstOrNull?.id)),
    );
  }

  Future<void> _refreshVisibleSources() async {
    final visible = widget.store.visibleSources;
    if (!visible.any((source) => source.id == _source.id)) {
      setState(() {
        _source = visible.firstOrNull ?? SourceSite.hongguo;
        _allSources = false;
        unawaited(_catalogLoader.cancel());
        _catalogLoader.reset(clearSearch: true, loading: visible.isNotEmpty);
      });
    }
    if (visible.isEmpty) return;
    final loadDramas = !_onlineSearch || _submittedQuery.isEmpty;
    await Future.wait<void>([
      _loadCategories(),
      if (loadDramas) _load(useCache: true),
    ]);
  }

  Future<void> _openSettings() async {
    await Navigator.push<void>(
      context,
      MaterialPageRoute<void>(
        builder: (_) =>
            SettingsScreen(repository: widget.repository, store: widget.store),
      ),
    );
    if (mounted) await _refreshVisibleSources();
  }

  Future<void> _chooseDisplayMode() async {
    final selection = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('介面模式'),
        children: [
          RadioGroup<String>(
            groupValue: widget.store.displayMode,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in const {
                  'auto': '自動識別裝置',
                  'television': '電視／遙控器',
                  'standard': '手機／電腦',
                }.entries)
                  RadioListTile<String>(
                    value: mode.key,
                    autofocus: mode.key == widget.store.displayMode,
                    title: Text(mode.value),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selection != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setDisplayMode(selection),
      );
    }
  }

  Future<void> _televisionSearch() async {
    final query = await showDialog<String>(
      context: context,
      builder: (_) => TelevisionSearchDialog(
        initialValue: _search.text,
        title: _group.id == 'all'
            ? '搜尋已開放站源'
            : _onlineSearch
            ? '搜尋${_group.name}短劇'
            : '篩選目前已載入短劇',
        recentSearches: widget.store.recentSearches,
        onRemoveRecent: (query) => saveUserChange(
          context,
          () => widget.store.removeRecentSearch(query),
        ),
        onCancel: () => unawaited(widget.repository.cancelSuggestions()),
        suggestions: _searchSuggestions ? widget.repository.suggestions : null,
      ),
    );
    if (query != null && mounted) {
      _submitSearch(query);
    }
  }

  void _televisionBack() {
    if (_selectionMode) {
      _cancelSelection();
    } else if (_tab != 0) {
      setState(() => _tab = 0);
    } else if (_search.text.isNotEmpty) {
      _search.clear();
      _searchChanged('');
    }
  }

  @override
  void initState() {
    super.initState();
    _source = SourceSite.byId(widget.store.source);
    _allSources = widget.store.catalogView.allSources;
    _browser = CatalogBrowser(widget.repository);
    _catalogLoader = CatalogLoadController(_browser);
    _updater = LibraryUpdater(
      widget.repository,
      widget.store,
      onCatalogChanged: _catalogUpdated,
    )..addListener(_updateChanged);
    _updater.startWatching();
    widget.repository.catalogUpdates.addListener(_metadataChanged);
    if (widget.store.visibleSources.isNotEmpty) {
      _load(useCache: true);
      _loadCategories();
    } else {
      _catalogLoader.reset(loading: false);
    }
  }

  @override
  void dispose() {
    _updater.removeListener(_updateChanged);
    _updater.dispose();
    _cacheRefreshTimer?.cancel();
    widget.repository.catalogUpdates.removeListener(_metadataChanged);
    _categoryGeneration++;
    unawaited(_catalogLoader.cancel());
    _browser.dispose();
    unawaited(widget.repository.cancelSuggestions());
    _debounce?.cancel();
    _search.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _metadataChanged() {
    final drama = widget.repository.catalogUpdates.latest;
    if (!mounted || drama == null || !widget.store.allowsSource(drama.source)) {
      return;
    }
    setState(() => _catalogLoader.updateDramas({drama.id: drama}));
    unawaited(saveUserChange(context, () => widget.store.refreshDrama(drama)));
  }

  Future<void> _load({
    bool more = false,
    bool useCache = false,
    bool force = false,
    bool cacheOnly = false,
    bool retryFailed = false,
  }) async {
    if (_showRecommendations) return;
    final group = _group;
    final query = _onlineSearch ? _search.text.trim() : '';
    await _catalogLoader.load(
      group,
      category: _category,
      query: query,
      more: more,
      useCache: useCache,
      force: force,
      cacheOnly: cacheOnly,
      retryFailed: retryFailed,
      onChanged: () {
        if (!mounted) return;
        setState(() {
          if (query.isNotEmpty) _categorySelections[group.id] = '';
        });
      },
      onItems: (items) {
        if (!mounted) return;
        unawaited(
          saveUserChange(context, () => widget.store.refreshDramas(items)),
        );
      },
    );
  }

  void _changeSource(SourceSite source, {bool allSources = false}) {
    if (_source.id == source.id && _allSources == allSources) {
      return;
    }
    _debounce?.cancel();
    _search.clear();
    setState(() {
      _showRecommendations = false;
      _selectionMode = false;
      _selectedDramas.clear();
      _updateNotice = false;
      _source = source;
      _allSources = allSources;
      _catalogLoader.reset(clearSearch: true);
    });
    unawaited(
      saveUserChange(
        context,
        () => widget.store.setCatalogSource(source.id, allSources: allSources),
      ),
    );
    if (_scroll.hasClients) {
      _scroll.jumpTo(0);
    }
    _load(useCache: true);
    _loadCategories();
  }

  void _searchChanged(String query) {
    _debounce?.cancel();
    _selectionMode = false;
    _selectedDramas.clear();
    if (_onlineSearch && (_loading || _loadingMore)) {
      unawaited(_catalogLoader.cancel());
    }
    setState(() {});
    if (_onlineSearch && query.trim().isEmpty) {
      _debounce = Timer(const Duration(milliseconds: 300), () => _load());
    }
  }

  bool _aggregateSearching = false;

  Future<void> _aggregateSearch() async {
    final query = _search.text.trim();
    if (query.isEmpty) return;
    setState(() => _aggregateSearching = true);
    try {
      final summary = await widget.repository.aggregateSearch(query);
      if (!mounted) return;
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (sheetContext) => _AggregateSearchSheet(
          summary: summary,
          query: query,
          onOpen: _openDrama,
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('聚合搜索失敗：$error')));
      }
    } finally {
      if (mounted) setState(() => _aggregateSearching = false);
    }
  }

  void _submitSearch(String query) {
    if (_showRecommendations) {
      _showRecommendations = false;
      _categorySelections[_group.id] = '';
    }
    _selectionMode = false;
    _selectedDramas.clear();
    _search.text = query.trim();
    _debounce?.cancel();
    if (_search.text.isNotEmpty) {
      unawaited(
        saveUserChange(
          context,
          () => widget.store.rememberSearch(_search.text),
        ),
      );
    }
    if (_onlineSearch) {
      _load();
    } else {
      setState(() {});
    }
  }

  Future<void> _batchDownloadSearch() async {
    final query = _search.text.trim();
    if (query.isEmpty || _batchDownloading) return;
    setState(() => _batchDownloading = true);
    try {
      final summary = await widget.repository.batchSearchDownload(
        _group.id,
        query,
      );
      if (!mounted) return;
      final failedText = summary.failed.isEmpty
          ? ''
          : '；${summary.failed.length} 部未取得分集';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '批量下載已加入 ${summary.added} 集（共 ${summary.dramas} 部）$failedText',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('批量下載失敗：$error')));
    } finally {
      if (mounted) setState(() => _batchDownloading = false);
    }
  }

  Future<void> _chooseCatalogView() async {
    final selected = await chooseCatalogView(context, widget.store.catalogView);
    if (selected != null && mounted) {
      await saveUserChange(
        context,
        () => widget.store.setCatalogView(selected),
      );
      if (mounted && _scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _openDrama(Drama drama, {bool resume = false, bool download = false}) {
    _pauseCatalog();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DetailScreen(
          drama: drama,
          repository: widget.repository,
          store: widget.store,
          resumeOnOpen: resume,
          downloadOnOpen: download,
        ),
      ),
    );
  }

  void _changeTab(int tab) => setState(() {
    _tab = tab;
    _selectionMode = false;
    _selectedDramas.clear();
  });

  void _cancelSelection() => setState(() {
    _selectionMode = false;
    _selectedDramas.clear();
  });

  void _selectDrama(Drama drama) {
    if (!widget.store.canDownload ||
        !widget.repository.supportsDownloads ||
        !widget.repository.sourceCapabilities(drama.source).downloads ||
        !widget.store.allowsSource(drama.source)) {
      return;
    }
    if (!_selectedDramas.containsKey(drama.id) &&
        _selectedDramas.length >= BatchDownloads.maxDramas) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('一次最多選擇 50 部短劇，請分批下載')));
      return;
    }
    setState(() {
      _selectionMode = true;
      if (_selectedDramas.remove(drama.id) == null) {
        _selectedDramas[drama.id] = drama;
      }
    });
  }

  void _downloadSelected() {
    if (!widget.store.canDownload || _selectedDramas.isEmpty) return;
    _pauseCatalog();
    Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => BatchDownloadScreen(
          repository: widget.repository,
          store: widget.store,
          dramas: _selectedDramas.values.toList(),
        ),
      ),
    );
  }

  void _dramaActions(Drama drama) => showDramaActions(
    context,
    drama: drama,
    store: widget.store,
    onContinue: () => _openDrama(drama, resume: true),
    onDownload:
        widget.repository.supportsDownloads &&
            widget.store.canDownload &&
            widget.repository.sourceCapabilities(drama.source).downloads
        ? () => _openDrama(drama, download: true)
        : null,
    onSelect:
        widget.repository.supportsDownloads &&
            widget.store.canDownload &&
            widget.repository.sourceCapabilities(drama.source).downloads
        ? () => _selectDrama(drama)
        : null,
  );

  Widget _catalogTile(
    Drama drama, {
    FocusNode? focusNode,
    VoidCallback? onFocus,
  }) {
    final following = widget.store.following(drama.id);
    final canSelect =
        widget.store.canDownload &&
        widget.repository.supportsDownloads &&
        widget.repository.sourceCapabilities(drama.source).downloads;
    return DramaTile(
      key: ValueKey(drama.id),
      drama: drama,
      repository: widget.repository,
      focusNode: focusNode,
      onFocus: onFocus,
      onTap: () => _selectionMode ? _selectDrama(drama) : _openDrama(drama),
      onLongPress: canSelect ? () => _selectDrama(drama) : null,
      onMore: () => _dramaActions(drama),
      actions: DramaActionButton(
        drama: drama,
        onPressed: () => _dramaActions(drama),
      ),
      selected: _selectionMode ? _selectedDramas.containsKey(drama.id) : null,
      badge: following == null
          ? null
          : '${following.status.label}${following.newEpisodes > 0 ? ' · 更新 ${following.newEpisodes} 集' : ''}',
    );
  }

  void _pauseCatalog() {
    _debounce?.cancel();
    unawaited(_catalogLoader.cancel());
    unawaited(widget.repository.cancelSuggestions());
    setState(() {});
  }

  bool get _supportsVipFilter =>
      _group.sources.any((source) => source.id == 'huangdou');
  bool get _hideVip => _supportsVipFilter && widget.store.hideVip;

  List<Drama> get _visible {
    final allowed = widget.store.sources.map((site) => site.id).toSet();
    final access = (
      widget.store.profileEpoch,
      widget.store.profile.id,
      allowed.join('\u0000'),
    );
    return _derivedCatalog.select(
      rows: _items,
      revision: _catalogLoader.revision,
      access: access,
      allowedSources: allowed,
      scope: _group.id,
      category: _category,
      query: _search.text.trim().toLowerCase(),
      hideVip: _hideVip,
      online: _onlineSearch,
      view: widget.store.catalogView,
    );
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) => LayoutBuilder(
      builder: (context, constraints) {
        final television = AppLayout.isTelevision(context);
        final desktop = constraints.maxWidth >= 840;
        final scaffold = Scaffold(
          appBar: AppBar(
            toolbarHeight: television ? 64 : null,
            titleSpacing: 12,
            title: _selectionMode
                ? const Text(
                    '選擇短劇',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  )
                : _tab == 0
                ? PopupMenuButton<SourceGroup>(
                    key: const ValueKey('source-switch'),
                    tooltip: '切換站源',
                    enabled: _sourceGroups.length > 1,
                    onSelected: _changeGroup,
                    itemBuilder: (_) => [
                      for (final group in _sourceGroups)
                        PopupMenuItem(
                          value: group,
                          child: Row(
                            children: [
                              Expanded(child: Text(group.name)),
                              if (group.id == _group.id)
                                const Icon(Icons.check_rounded, size: 20),
                            ],
                          ),
                        ),
                    ],
                    child: SizedBox(
                      height: 48,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Flexible(
                            child: Text(
                              _group.name,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          if (_sourceGroups.length > 1)
                            const Icon(Icons.expand_more_rounded),
                        ],
                      ),
                    ),
                  )
                : const Text(appName),
            actions: [
              if (_selectionMode) ...[
                TextButton(
                  key: const ValueKey('clear-catalog-selection'),
                  onPressed: _selectedDramas.isEmpty
                      ? null
                      : () => setState(_selectedDramas.clear),
                  child: const Text('清空'),
                ),
                TextButton(
                  key: const ValueKey('cancel-catalog-selection'),
                  onPressed: _cancelSelection,
                  child: const Text('取消'),
                ),
              ] else ...[
                if (_tab == 1)
                  IconButton(
                    key: const ValueKey('follow-lan-sync'),
                    tooltip: '追劇同步',
                    onPressed: () => openLanSync(context),
                    icon: const Icon(Icons.sync_rounded),
                  ),
                if (_tab == 0) ...[
                  if (!_showRecommendations)
                    IconButton(
                      tooltip: '排序與篩選 · ${widget.store.catalogView.sort.label}',
                      onPressed: _chooseCatalogView,
                      color:
                          widget.store.catalogView.sort != CatalogSort.source ||
                              widget.store.catalogView.release.isNotEmpty
                          ? Theme.of(context).colorScheme.primary
                          : null,
                      icon: const Icon(Icons.sort_rounded),
                    ),
                  IconButton(
                    key: const ValueKey('open-rankings'),
                    tooltip: '排行榜',
                    onPressed: widget.store.visibleSources.isEmpty
                        ? null
                        : _openRankings,
                    icon: const Icon(Icons.leaderboard_outlined),
                  ),
                  if (!_showRecommendations &&
                      widget.store.canDownload &&
                      widget.repository.supportsDownloads)
                    IconButton(
                      key: const ValueKey('select-catalog-dramas'),
                      tooltip: '多選下載',
                      onPressed: () => setState(() => _selectionMode = true),
                      icon: const Icon(Icons.checklist_rounded),
                    ),
                  IconButton(
                    key: const ValueKey('toggle-search'),
                    tooltip: _searchVisible ? '收起搜索' : '搜索',
                    icon: Icon(
                      _searchVisible
                          ? Icons.search_off_rounded
                          : Icons.search_rounded,
                    ),
                    onPressed: _toggleSearch,
                  ),
                ],
                if (_tab == 0 &&
                    !_showRecommendations &&
                    constraints.maxWidth >= 400)
                  RefreshAction(
                    key: const ValueKey('catalog-refresh'),
                    loading:
                        _loading ||
                        _loadingMore ||
                        _categoriesLoading ||
                        _group.sources.any(
                          (source) => _updater.busy(source.id),
                        ),
                    tooltip: '更新劇庫',
                    onPressed: widget.store.visibleSources.isEmpty
                        ? null
                        : _refreshCatalog,
                  ),
                PopupMenuButton<String>(
                  tooltip: '更多',
                  onSelected: (value) {
                    if (value == 'update') {
                      _refreshCatalog();
                    } else if (value == 'sources') {
                      _manageSources();
                    } else if (value == 'settings') {
                      _openSettings();
                    } else if (value == 'users') {
                      Navigator.push(
                        context,
                        MaterialPageRoute<void>(
                          builder: (_) => ProfilesScreen(store: widget.store),
                        ),
                      );
                    } else if (value == 'display') {
                      _chooseDisplayMode();
                    } else if (value == 'about') {
                      showAboutDialog(
                        context: context,
                        applicationName: appName,
                        applicationVersion: AppLayout.versionOf(context),
                        applicationIcon: const Icon(
                          Icons.play_circle_filled_rounded,
                          size: 48,
                          color: Color(0xFFFF765F),
                        ),
                        children: [
                          const Text('獨立執行，開啟即可瀏覽與播放。觀看記錄與追劇收藏會儲存在目前裝置。'),
                        ],
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    if (_tab == 0 &&
                        !_showRecommendations &&
                        constraints.maxWidth < 400)
                      PopupMenuItem(
                        value: 'update',
                        enabled:
                            widget.store.visibleSources.isNotEmpty &&
                            !_group.sources.any(
                              (source) => _updater.busy(source.id),
                            ),
                        child: const Text('更新劇庫'),
                      ),
                    if (widget.repository.supportsSourceManagement)
                      const PopupMenuItem(
                        value: 'sources',
                        child: Text('站源管理'),
                      ),
                    const PopupMenuItem(value: 'users', child: Text('使用者管理')),
                    const PopupMenuItem(
                      value: 'settings',
                      child: Text('設定與備份'),
                    ),
                    const PopupMenuItem(value: 'display', child: Text('介面模式')),
                    const PopupMenuItem(
                      value: 'about',
                      child: Text('關於$appName'),
                    ),
                  ],
                ),
              ],
              const SizedBox(width: 8),
            ],
          ),
          body: SafeArea(
            top: false,
            child: Row(
              children: [
                if (television) ...[
                  SizedBox(
                    width: 164,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(8, 24, 8, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (final entry in [
                            (Icons.explore_rounded, '探索'),
                            (Icons.bookmark_rounded, '追劇'),
                            (Icons.history_rounded, '最近观看'),
                            if (widget.store.canDownload)
                              (Icons.download_rounded, '下載'),
                          ].indexed)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 14),
                              child: RemoteButton(
                                key: ValueKey('tv-nav-${entry.$1}'),
                                label: entry.$2.$2,
                                icon: entry.$2.$1,
                                selected: _tab == entry.$1,
                                autofocus: entry.$1 == 0,
                                onPressed: () => _changeTab(entry.$1),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const VerticalDivider(width: 1),
                ] else if (desktop) ...[
                  SizedBox(
                    width: _railWidth,
                    child: NavigationRail(
                      selectedIndex: _tab,
                      onDestinationSelected: _changeTab,
                      labelType: NavigationRailLabelType.all,
                      groupAlignment: -.8,
                      destinations: [
                        NavigationRailDestination(
                          icon: Icon(Icons.explore_outlined),
                          selectedIcon: Icon(Icons.explore),
                          label: Text('探索'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.bookmark_border_rounded),
                          selectedIcon: Icon(Icons.bookmark_rounded),
                          label: Text('追劇'),
                        ),
                        NavigationRailDestination(
                          icon: Icon(Icons.history_rounded),
                          label: Text('最近观看'),
                        ),
                        if (widget.store.canDownload)
                          NavigationRailDestination(
                            icon: Icon(Icons.download_outlined),
                            selectedIcon: Icon(Icons.download_rounded),
                            label: Text('下載'),
                          ),
                      ],
                    ),
                  ),
                  MouseRegion(
                    cursor: SystemMouseCursors.resizeLeftRight,
                    child: GestureDetector(
                      onHorizontalDragUpdate: (d) => setState(() {
                        _railWidth = (_railWidth + d.delta.dx).clamp(
                          120.0,
                          320.0,
                        );
                      }),
                      child: const VerticalDivider(width: 6, thickness: 1),
                    ),
                  ),
                ],
                Expanded(
                  child: _tab == 0
                      ? widget.store.visibleSources.isEmpty
                            ? _emptySourcesPanel()
                            : _catalog(selectionInBody: desktop || television)
                      : _tab == 3
                      ? DownloadsScreen(
                          repository: widget.repository,
                          store: widget.store,
                          embedded: true,
                        )
                      : SavedLibrary(
                          key: ValueKey('saved-tab-$_tab'),
                          repository: widget.repository,
                          store: widget.store,
                          history: _tab == 2,
                          onOpen: _openDrama,
                          onContinue: (drama) =>
                              _openDrama(drama, resume: true),
                          onDownload:
                              widget.repository.supportsDownloads &&
                                  widget.store.canDownload
                              ? (drama) => _openDrama(drama, download: true)
                              : null,
                        ),
                ),
              ],
            ),
          ),
          bottomNavigationBar: desktop || television
              ? null
              : _selectionMode
              ? _selectionBar()
              : AppBottomNavigation(
                  selectedIndex: _tab,
                  onDestinationSelected: _changeTab,
                  destinations: [
                    NavigationDestination(
                      icon: Icon(Icons.explore_outlined),
                      selectedIcon: Icon(Icons.explore),
                      label: '探索',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.bookmark_border_rounded),
                      selectedIcon: Icon(Icons.bookmark_rounded),
                      label: '追劇',
                    ),
                    NavigationDestination(
                      icon: Icon(Icons.history_rounded),
                      label: '最近观看',
                    ),
                    if (widget.store.canDownload)
                      NavigationDestination(
                        icon: Icon(Icons.download_outlined),
                        selectedIcon: Icon(Icons.download_rounded),
                        label: '下載',
                      ),
                  ],
                ),
        );
        if (!television && !_selectionMode) return scaffold;
        return PopScope(
          canPop:
              !_selectionMode &&
              (!television || _tab == 0 && _search.text.isEmpty),
          onPopInvokedWithResult: (didPop, result) {
            if (!didPop) _televisionBack();
          },
          child: CallbackShortcuts(
            bindings: {
              const SingleActivator(LogicalKeyboardKey.escape): () =>
                  Navigator.of(context).maybePop(),
              const SingleActivator(LogicalKeyboardKey.goBack): () =>
                  Navigator.of(context).maybePop(),
            },
            child: scaffold,
          ),
        );
      },
    ),
  );
}

class _AggregateSearchSheet extends StatelessWidget {
  const _AggregateSearchSheet({
    required this.summary,
    required this.query,
    required this.onOpen,
  });
  final AggregateSearchSummary summary;
  final String query;
  final void Function(Drama drama) onOpen;

  @override
  Widget build(BuildContext context) {
    final groups = summary.groups;
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '跨站聚合搜索 · $query',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (summary.failedSources.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Text(
                  '以下站源搜索失敗：${summary.failedSources.join(', ')}',
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            if (groups.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 12),
                child: Text('沒有站源返回結果'),
              )
            else
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  children: [
                    for (final group in groups) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
                        child: Row(
                          children: [
                            Text(
                              group.source.entryName,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(width: 8),
                            if (group.successRate > 0)
                              Chip(
                                label: Text(
                                  '成功率 ${group.successRate.toStringAsFixed(0)}%',
                                ),
                                visualDensity: VisualDensity.compact,
                              ),
                            if (group.degraded)
                              Chip(
                                label: const Text('低成功率 · 降權'),
                                backgroundColor: Theme.of(
                                  context,
                                ).colorScheme.errorContainer,
                                visualDensity: VisualDensity.compact,
                              ),
                            if (group.warning.isNotEmpty)
                              Expanded(
                                child: Text(
                                  group.warning,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (group.dramas.isEmpty)
                        const Padding(
                          padding: EdgeInsets.only(left: 8, bottom: 4),
                          child: Text(
                            '沒有符合的作品',
                            style: TextStyle(fontSize: 13),
                          ),
                        )
                      else
                        for (final drama in group.dramas.take(8))
                          ListTile(
                            dense: true,
                            title: Text(drama.title),
                            subtitle: Text(
                              drama.episodes > 0
                                  ? episodeStreamCountLabel(
                                      drama.category,
                                      drama.episodes,
                                      movie: isMovieDrama(drama),
                                    )
                                  : '',
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () {
                              Navigator.of(context).pop();
                              onOpen(drama);
                            },
                          ),
                    ],
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
