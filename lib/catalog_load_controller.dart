import 'catalog_browser.dart';
import 'core_bridge.dart';
import 'models.dart';

class CatalogLoadController {
  CatalogLoadController(this.browser);

  final CatalogBrowser browser;
  int _generation = 0;

  int begin() => ++_generation;

  bool isCurrent(int generation) => generation == _generation;

  void invalidate() {
    _generation++;
  }

  Future<void> cancel() async {
    invalidate();
    await browser.cancel();
  }

  Future<CatalogPage> load(
    int generation,
    SourceGroup group, {
    String category = '',
    String query = '',
    bool more = false,
    bool useCache = false,
    bool force = false,
    bool cacheOnly = false,
    void Function(CatalogPage)? onCached,
  }) async {
    if (!isCurrent(generation)) throw AppFailure('已取消載入');
    final result = await browser.load(
      group,
      category: category,
      query: query,
      more: more,
      useCache: useCache,
      force: force,
      cacheOnly: cacheOnly,
      onCached: onCached,
    );
    if (!isCurrent(generation)) throw AppFailure('已取消載入');
    return result;
  }
}
