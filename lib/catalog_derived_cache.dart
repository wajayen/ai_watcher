import 'dart:collection';

import 'catalog_browser.dart' show categoryKey;
import 'catalog_sort.dart';
import 'models.dart';

class CatalogDerivedCache {
  Object? _key, _access;
  List<Drama> _visible = const [];
  final _search = LinkedHashMap<Drama, String>();
  final _sort = CatalogSortKeys();
  int _characters = 0;

  String _searchText(Drama drama) {
    final cached = _search.remove(drama);
    if (cached != null) {
      _search[drama] = cached;
      return cached;
    }
    final text = normalizedSearchText(
      '${drama.title} ${drama.description} ${drama.tags.join(' ')}',
    );
    const budget = 4 * 1024 * 1024;
    if (text.length <= budget) {
      while (_search.isNotEmpty &&
          (_search.length >= 6000 || _characters + text.length > budget)) {
        _characters -= _search.remove(_search.keys.first)!.length;
      }
      _search[drama] = text;
      _characters += text.length;
    }
    return text;
  }

  List<Drama> select({
    required List<Drama> rows,
    required int revision,
    required Object access,
    required Set<String> allowedSources,
    required String scope,
    required String category,
    required String query,
    required bool hideVip,
    required bool online,
    required CatalogView view,
  }) {
    if (_access != access) {
      _access = access;
      _key = null;
      _visible = const [];
      _search.clear();
      _characters = 0;
      _sort.clear();
    }
    final key = (
      revision,
      access,
      scope,
      category,
      query,
      hideVip,
      online,
      view.sort,
      view.release,
    );
    if (_key == key) return _visible;
    final terms = query
        .trim()
        .split(RegExp(r'\s+'))
        .map(normalizedSearchText)
        .where((term) => term.isNotEmpty)
        .toList();
    final filtered = rows.where((drama) {
      if (!allowedSources.contains(drama.source)) return false;
      if (category.startsWith('local:') &&
          categoryKey(drama.category) != category.substring(6))
        return false;
      if (hideVip && drama.source == 'huangdou' && drama.vip) return false;
      return online ||
          terms.isEmpty ||
          terms.every(_searchText(drama).contains);
    });
    _visible = List.unmodifiable(sortCatalog(filtered, view, keys: _sort));
    _key = key;
    return _visible;
  }
}
