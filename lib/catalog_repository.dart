import 'aggregate_search.dart';
import 'catalog_updates.dart';
import 'models.dart';
import 'ranking_models.dart';
import 'app_failure.dart';

mixin CatalogRepository {
  final catalogUpdates = CatalogUpdates();

  SourceCapabilities sourceCapabilities(String source) => SourceCapabilities(
    search: sourceSearch(source),
    catalogPaged: source != 'dramasq' && source != 'chinaq',
  );

  bool supportsCategories(String source) => true;

  SourceSearch sourceSearch(String id) => switch (id) {
    'hongguo' => const SourceSearch(online: true, suggestions: true),
    'huangju' => const SourceSearch(online: true, paged: true),
    'mvffm' => const SourceSearch(online: true),
    _ => const SourceSearch(),
  };

  Future<AggregateSearchSummary> aggregateSearch(String query) async =>
      const AggregateSearchSummary(groups: [], failedSources: []);

  Future<void> cancelCatalog() async {}
  Future<void> cancelCatalogFor(Object owner) => cancelCatalog();
  Future<void> cancelDetailFor(Object owner) async {}
  Future<DramaDetail> detailFor(Object owner, Drama drama) => detail(drama);
  Future<CatalogPage> catalogFor(
    Object owner,
    String source, {
    required int page,
    required String query,
    required String category,
    required bool force,
  }) => catalog(
    source,
    page: page,
    query: query,
    category: category,
    force: force,
  );
  Future<List<Drama>> previewFor(
    Object owner,
    String source, {
    required String category,
  }) => catalogPreview(source, category: category);
  Future<void> cancelSuggestions() async {}
  Future<void> cancelRecommendations() async {}
  Future<Drama?> supplementMetadata(Drama drama) async => null;
  Future<CatalogPage> recommendations(
    String genre, {
    bool more = false,
    bool force = false,
  }) async => throw AppFailure('目前環境不支援紅果推薦');
  Future<List<RankingBoard>> rankingBoards() async => const [];
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async => throw AppFailure('目前環境不支援排行榜');
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => const [CatalogCategory.all];
  Future<List<String>> suggestions(String query) async => const [];
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  });
  Future<CatalogPage> cached(String source, {String category = ''});
  Future<List<Drama>> catalogPreview(
    String source, {
    required String category,
  }) async => const [];
  Future<String> cover(Drama drama, {bool force = false});
  Future<DramaDetail> detail(Drama drama);
}
