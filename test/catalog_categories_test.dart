import 'dart:async';

import 'package:watcher/app_build.dart';
import 'package:watcher/catalog_browser.dart';
import 'package:watcher/core_bridge.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/main.dart';
import 'package:watcher/models.dart';
import 'package:watcher/ranking_models.dart';
import 'package:watcher/widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

class CategoryRepository extends FixtureRepository {
  final categoryRequests = <String>[];
  Completer<CatalogPage>? pendingComic;
  bool failLegacy = false;
  bool paginate = false;
  final rankRequests = <String>[];

  @override
  Future<CatalogPage> cached(String source, {String category = ''}) async =>
      category.isEmpty
      ? cachedPages[source] ?? CatalogPage([])
      : CatalogPage([]);

  @override
  Future<List<CatalogCategory>> categories(
    String source, {
    bool force = false,
  }) async => switch (source) {
    'hongguo' => const [
      CatalogCategory.all,
      CatalogCategory('short_play', '真人剧'),
      CatalogCategory('comic_series', '漫剧'),
      CatalogCategory('ai_series', 'AI 劇'),
    ],
    'huangguo-video' => const [CatalogCategory.all, CatalogCategory('2', '短片')],
    'huangguoai' => const [
      CatalogCategory.all,
      CatalogCategory('ai-duanju', 'AI 短劇'),
      CatalogCategory('ai-manju', 'AI 漫劇'),
    ],
    'cloudfront' => const [
      CatalogCategory.all,
      CatalogCategory('old-short', 'AI成人短剧'),
    ],
    _ => const [CatalogCategory.all],
  };

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async {
    categoryRequests.add('$source|$category|$page');
    if (source == 'cloudfront' && failLegacy) throw AppFailure('合成入口失敗');
    if (category == 'ai-manju' && pendingComic != null) {
      return pendingComic!.future;
    }
    return CatalogPage(
      [
        Drama(
          id: '$source:$category:$page',
          source: source,
          title: '$source · ${category.isEmpty ? '全部' : category}',
          category: source == 'hongguo' ? '異能' : '',
        ),
      ],
      page: page,
      hasMore: paginate && source == 'huangguo-video' && page == 1,
    );
  }

  @override
  Future<List<RankingBoard>> rankingBoards() async => const [
    RankingBoard(id: 'hongguo-hot', source: 'hongguo', name: '總熱播榜'),
    RankingBoard(id: 'hongguo-real', source: 'hongguo', name: '真人劇榜'),
  ];

  @override
  Future<RankingPage> rankings(
    String board, {
    int page = 1,
    bool force = false,
  }) async {
    rankRequests.add('$board|$page|$force');
    return RankingPage(
      items: [
        RankingItem(
          (page - 1) * 20 + 1,
          Drama(
            id: 'hongguo:rank:$board:$page',
            source: 'hongguo',
            title: '合成榜單第$page頁',
          ),
        ),
      ],
      page: page,
      hasMore: page == 1,
    );
  }
}

class PagedSearchRepository extends CategoryRepository {
  @override
  SourceSearch sourceSearch(String id) => id == 'huangguo-video'
      ? const SourceSearch(online: true, paged: true)
      : super.sourceSearch(id);
}

class MoviePreviewRepository extends CategoryRepository {
  final completed = Completer<CatalogPage>();
  static const movie = Drama(
    id: 'mvffm:sample',
    source: 'mvffm',
    title: '合成電影',
  );

  @override
  Future<List<Drama>> catalogPreview(
    String source, {
    required String category,
  }) async => const [movie];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) => completed.future;
}

void main() {
  test(
    'movie catalog displays confirmed titles while its page is still loading',
    () async {
      if (!allSourcesEnabled) return;
      final repository = MoviePreviewRepository();
      final browser = CatalogBrowser(repository);
      final preview = Completer<CatalogPage>();
      final finalPage = browser.load(
        SourceGroup('movie', '電影', [SourceSite.byId('mvffm')]),
        onCached: (page) {
          if (page.items.isNotEmpty && !preview.isCompleted) {
            preview.complete(page);
          }
        },
      );
      try {
        final first = await preview.future.timeout(const Duration(seconds: 3));
        expect(repository.completed.isCompleted, isFalse);
        expect(first.items.single.id, MoviePreviewRepository.movie.id);
        expect(first.fresh, isFalse);
      } finally {
        repository.completed.complete(
          CatalogPage(const [MoviePreviewRepository.movie]),
        );
      }
      expect(
        (await finalPage).items.single.id,
        MoviePreviewRepository.movie.id,
      );
    },
  );
  test(
    'mixed catalog search only paginates sources that advertise it',
    () async {
      final repository = PagedSearchRepository()..paginate = true;
      final browser = CatalogBrowser(repository);
      final group = SourceGroup('mixed', '混合', [
        SourceSite.hongguo,
        SourceSite.byId('huangguo-video'),
        SourceSite.byId('huangguoai'),
      ]);
      final first = await browser.load(group, query: 'sample');
      expect(first.items, hasLength(3));
      expect(first.hasMore, isTrue);
      repository.categoryRequests.clear();
      final next = await browser.load(group, query: 'sample', more: true);
      expect(repository.categoryRequests, ['huangguo-video||2']);
      expect(next.items, hasLength(4));
      expect(next.hasMore, isFalse);
    },
  );
  test('category aliases have stable keys independent of display text', () {
    expect(categoryKey('漫剧'), categoryKey('漫剧'));
    expect(categoryKey('AI成人短剧'), categoryKey('AI短剧'));
    expect(categoryName('AI换脸'), 'AI 換臉');
  });

  Future<LocalStore> mount(
    WidgetTester tester,
    CategoryRepository repository, {
    String source = 'hongguo',
    double width = 390,
    double scale = 1,
  }) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    addTearDown(store.dispose);
    await store.setSource(source);
    await tester.pumpWidget(DuanjuApp(repository: repository, store: store));
    await tester.pumpAndSettle();
    return store;
  }

  for (final width in [390.0, 320.0]) {
    testWidgets('compact home keeps search collapsed at $width', (
      tester,
    ) async {
      await mount(
        tester,
        CategoryRepository(),
        width: width,
        scale: width == 320 ? 2 : 1,
      );
      expect(find.byType(TextField), findsNothing);
      final coverTop = tester.getTopLeft(find.byType(DramaCover).first).dy;
      expect(coverTop, lessThan(150));
      final switcher = find.byKey(const ValueKey('source-switch'));
      final rankings = find.byKey(const ValueKey('open-rankings'));
      expect(
        tester.getCenter(switcher).dy,
        closeTo(tester.getCenter(rankings).dy, 2),
      );
      await tester.tap(find.byKey(const ValueKey('toggle-search')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('toggle-search')));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      expect(tester.getTopLeft(find.byType(DramaCover).first).dy, coverTop);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'one Huangguo source merges catalogs and categories and rejects stale replies',
    (tester) async {
      final repository = CategoryRepository();
      await mount(tester, repository, source: 'huangguoai');
      expect(find.text('黃果'), findsOneWidget);
      expect(find.text('入口'), findsNothing);
      expect(find.text('舊版'), findsNothing);
      expect(
        repository.categoryRequests.toSet(),
        containsAll(['huangguo-video||1', 'huangguoai||1', 'cloudfront||1']),
      );
      expect(find.text('AI成人短剧'), findsNothing);
      expect(find.text('AI 短劇'), findsOneWidget);
      Future<void> choose(String name) async {
        final chip = find.widgetWithText(ChoiceChip, name);
        await tester.ensureVisible(chip);
        await tester.tap(chip);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 250));
      }

      final pending = Completer<CatalogPage>();
      repository.pendingComic = pending;
      await choose('AI 漫劇');
      await choose('AI 短劇');
      await tester.pumpAndSettle();
      pending.complete(
        CatalogPage(const [
          Drama(id: 'huangguoai:stale', source: 'huangguoai', title: '過期分類結果'),
        ]),
      );
      await tester.pumpAndSettle();
      expect(find.text('過期分類結果'), findsNothing);
      expect(
        repository.categoryRequests,
        containsAll(['huangguoai|ai-duanju|1', 'cloudfront|old-short|1']),
      );
      expect(find.text('huangguoai · ai-duanju'), findsOneWidget);
      expect(find.text('cloudfront · old-short'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    skip: !allSourcesEnabled,
  );

  test(
    'remote content types never hide fine categories from cached pages',
    () async {
      final repository = CategoryRepository();
      repository.cachedPages['hongguo'] = CatalogPage(const [
        Drama(
          id: 'hongguo:old1',
          source: 'hongguo',
          title: '快取劇甲',
          category: '都市',
        ),
        Drama(
          id: 'hongguo:old2',
          source: 'hongguo',
          title: '快取劇乙',
          category: '成長',
        ),
      ], page: 7);
      final browser = CatalogBrowser(repository);
      const group = SourceGroup('hongguo', '紅果', [SourceSite.hongguo]);
      await browser.loadCategories(group);
      await browser.load(group, category: 'category:comic-drama');
      expect(
        browser.categories(group).map((category) => category.name),
        containsAll(['真人劇', '漫劇', 'AI 劇', '都市', '成長', '異能']),
      );
      final local = await browser.load(group, category: 'local:都市');
      expect(local.items.map((drama) => drama.id), contains('hongguo:old1'));
    },
  );

  test(
    'group pagination retries failed member without skipping or reloading exhausted members',
    () async {
      final repository = CategoryRepository()
        ..failLegacy = true
        ..paginate = true;
      final browser = CatalogBrowser(repository);
      final group = SourceGroup.fromSources(
        SourceSite.knownValues,
      ).firstWhere((group) => group.id == 'huangguo');
      final first = await browser.load(group);
      expect(first.items.length, 2);
      expect(first.warning, contains('合成入口失敗'));
      repository.failLegacy = false;
      await browser.load(group, retryFailed: true);
      final next = await browser.load(group, more: true);
      expect(
        repository.categoryRequests
            .where((request) => request == 'cloudfront||1')
            .length,
        2,
      );
      expect(repository.categoryRequests, contains('huangguo-video||2'));
      expect(repository.categoryRequests, isNot(contains('huangguoai||2')));
      expect(next.items.length, 4);
      expect(next.warning, isEmpty);
    },
  );

  testWidgets(
    'rankings are separate from categories and preserve upstream rank numbers',
    (tester) async {
      final repository = CategoryRepository();
      await mount(tester, repository);
      await tester.tap(find.byKey(const ValueKey('open-rankings')));
      await tester.pumpAndSettle();
      expect(repository.rankRequests, ['hongguo-hot|1|false']);
      expect(find.text('總熱播榜'), findsOneWidget);
      await tester.tap(find.text('載入更多'));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('rank-21-hongguo:rank:hongguo-hot:2')),
        findsOneWidget,
      );
      await tester.tap(find.text('真人劇榜'));
      await tester.pumpAndSettle();
      expect(repository.rankRequests.last, 'hongguo-real|1|false');
      expect(
        find.byKey(const ValueKey('rank-21-hongguo:rank:hongguo-hot:2')),
        findsNothing,
      );
      expect(repository.categoryRequests, ['hongguo||1']);
      expect(tester.takeException(), isNull);
    },
  );
}
