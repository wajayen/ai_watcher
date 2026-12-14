import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/app_routes.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/source_status.dart';
import 'package:watcher/sources_screen.dart';
import 'fixtures.dart';

class _PollingRepository extends FixtureRepository {
  int statusCalls = 0;

  @override
  Future<SourceStatus> sourceStatus(String source) async {
    statusCalls++;
    return SourceStatus.fromJson({'source': source, 'running': true});
  }
}

void main() {
  testWidgets(
    'SourcesScreen pauses polling when covered and refreshes on return',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = LocalStore.forTesting(preferences);
      addTearDown(store.dispose);
      final repo = _PollingRepository();

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [appRouteObserver],
          home: SourcesScreen(repository: repo, store: store),
        ),
      );
      await tester.pump();
      final initialCalls = repo.statusCalls;
      expect(initialCalls, greaterThan(0));

      final navigator = tester.state<NavigatorState>(find.byType(Navigator));
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('covered')),
        ),
      );
      await tester.pumpAndSettle();
      final coveredCalls = repo.statusCalls;

      await tester.pump(const Duration(seconds: 4));
      expect(repo.statusCalls, coveredCalls);

      navigator.pop();
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(repo.statusCalls, greaterThan(coveredCalls));
    },
  );
}
