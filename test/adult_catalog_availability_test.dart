import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/main.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/app_build.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/library_updater.dart';
import 'package:watcher/sources_screen.dart';
import '../test/sources_test.dart' show SourceFixtureRepository;

void main() {
  test(
    'paused adult catalogs retain identity and permissions but leave automatic browsing',
    () async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = LocalStore.forTesting(preferences);
      try {
        for (final id in ['18jav', 'avjoy']) {
          final source = SourceSite.byId(id);
          expect(source.id, id);
          expect(source.stage, 'active');
          expect(source.catalogEnabled, isFalse);
          expect(source.catalogPausedReason, isNotEmpty);
          expect(SourceSite.retiredIDs.contains(id), isFalse);
          if (allSourcesEnabled) {
            expect(store.allowsSource(id), isTrue);
            expect(store.visibleSourceIDs.contains(id), isTrue);
          }
        }
        if (allSourcesEnabled) {
          final adult = SourceGroup.fromSources(
            store.visibleSources,
          ).singleWhere((g) => g.id == 'adult');
          expect(adult.sources.map((s) => s.id), [
            'avbebe', 'tinyavideo', 'xiaoyakankan', 'missav', 'jable',
            '85xvideo', 'hohoj', 'javninja', 'njavtv', 'supjav', 'javfilms',
            'goodav17', 'hayav', 'getav', 'ggjav', 'bestjavporn', 'javdock',
            'njav', 'thanju', '3kor', 'av01', 'tktube', 'ikanbot',
          ]);
          expect(
            store.sources.map((s) => s.id),
            containsAll(['18jav', 'avjoy']),
          );
          final repository = SourceFixtureRepository();
          final updater = LibraryUpdater(repository, store);
          await updater.update(
            store.sources.where((s) => s.groupId == 'adult'),
          );
          expect(
            repository.operations,
            containsAll([
              'avbebe:update',
              'tinyavideo:update',
              'xiaoyakankan:update',
            ]),
          );
          expect(
            repository.operations.any(
              (s) => s.startsWith('18jav:') || s.startsWith('avjoy:'),
            ),
            isFalse,
          );
          updater.dispose();
        }
      } finally {
        store.dispose();
      }
    },
  );
  testWidgets(
    'paused-only selection explains why browsing is unavailable and opens management',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      addTearDown(store.dispose);
      for (final source in store.sources.where(
        (source) => source.catalogEnabled,
      )) {
        await store.setSourceVisible(source.id, false);
      }
      final repository = SourceFixtureRepository();
      await tester.pumpWidget(DuanjuApp(repository: repository, store: store));
      await tester.pumpAndSettle();
      expect(find.text('已勾選的站源暫停瀏覽'), findsOneWidget);
      expect(find.textContaining('HTTP 403'), findsOneWidget);
      expect(repository.requests, isEmpty);
      await tester.tap(find.text('站源管理'));
      await tester.pumpAndSettle();
      final management = tester.widget<SourcesScreen>(
        find.byType(SourcesScreen),
      );
      expect(management.initialSource, '18jav');
      expect(store.visibleSourceIDs, {'18jav', 'avjoy'});
    },
    skip: !allSourcesEnabled,
  );
}
