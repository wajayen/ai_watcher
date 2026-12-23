import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/app_shutdown.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/source_status.dart';
import 'package:watcher/sources_screen.dart';
import 'fixtures.dart';

class _BusyRepository extends FixtureRepository {
  @override
  Future<SourceStatus> sourceStatus(String source) async {
    return SourceStatus.fromJson({
      'source': source,
      'running': true,
      'stage': '更新中',
      'completed': 3,
      'total': 10,
    });
  }
}

void main() {
  testWidgets(
    'SourcesScreen suppresses the shutdown curtain while updating',
    (tester) async {
      ShutdownCoordinator.current.suppressCurtain(false);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = LocalStore.forTesting(preferences);
      addTearDown(store.dispose);
      final repo = _BusyRepository();

      await tester.pumpWidget(
        MaterialApp(home: SourcesScreen(repository: repo, store: store)),
      );
      await tester.pump();

      expect(
        ShutdownCoordinator.current.curtainSuppressed.value,
        isTrue,
        reason: '站源管理頁更新期間應抑制全域灰幕',
      );
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      expect(find.text('更新中 · 3/10'), findsWidgets);

      tester.state<NavigatorState>(find.byType(Navigator)).pop();
      await tester.pumpAndSettle();
      expect(
        ShutdownCoordinator.current.curtainSuppressed.value,
        isFalse,
        reason: '離開站源管理頁後應恢復全域灰幕能力',
      );
    },
  );
}
