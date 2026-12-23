import 'dart:async';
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

class _HangingRepository extends FixtureRepository {
  final Completer<void> _hang = Completer<void>();

  @override
  bool get supportsSourceManagement => true;

  @override
  Future<SourceStatus> sourceStatus(String source) async {
    if (source == 'hongguo') {
      return SourceStatus.fromJson({
        'source': source,
        'running': true,
        'stage': '更新中',
        'completed': 3,
        'total': 10,
      });
    }
    return _hang.future.then(
      (_) => SourceStatus.fromJson({'source': source}),
    );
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

  testWidgets(
    'SourcesScreen recovers per source after a stuck status times out',
    (tester) async {
      ShutdownCoordinator.current.suppressCurtain(false);
      SharedPreferences.setMockInitialValues({});
      final preferences = await SharedPreferences.getInstance();
      final store = LocalStore.forTesting(preferences);
      addTearDown(store.dispose);
      final repo = _HangingRepository();

      await tester.pumpWidget(
        MaterialApp(home: SourcesScreen(repository: repo, store: store)),
      );
      await tester.pump();

      expect(find.text('更新中 · 3/10'), findsWidgets);
      expect(
        ShutdownCoordinator.current.curtainSuppressed.value,
        isTrue,
        reason: '站源更新期間頁面不應有全域灰幕',
      );

      await tester.pump(const Duration(seconds: 26));
      await tester.pump();

      expect(
        find.textContaining('TimeoutException'),
        findsWidgets,
        reason: '卡住的站源應在 25 秒超時後顯示錯誤並恢復可操作',
      );
      expect(find.text('更新中 · 3/10'), findsWidgets);
      for (var i = 0; i < 8; i++) {
        await tester.drag(find.byType(Scrollable).first, const Offset(0, -400));
        await tester.pump();
      }
      final buttons = tester.widgetList<FilledButton>(
        find.widgetWithText(FilledButton, '更新'),
      );
      expect(
        buttons.any((button) => button.onPressed != null),
        isTrue,
        reason: '其他站源卡片不應被卡住站源凍結',
      );
    },
  );
}
