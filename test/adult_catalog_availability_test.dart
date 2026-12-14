import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/app_build.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/library_updater.dart';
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
            'avbebe',
            'tinyavideo',
            'xiaoyakankan',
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
}
