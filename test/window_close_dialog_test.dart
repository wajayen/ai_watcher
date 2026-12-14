import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/main.dart';

void main() {
  test('falls back to force destroy when navigator context is null', () async {
    var destroyed = false;
    var retried = false;
    await showShutdownFailureDialog(
      context: null,
      failure: StateError('disk full'),
      onRetry: () => retried = true,
      onForceDestroy: () async => destroyed = true,
    );
    expect(destroyed, isTrue);
    expect(retried, isFalse);
  });

  testWidgets('shows retry and force-close actions when context is mounted', (
    tester,
  ) async {
    final navigatorKey = GlobalKey<NavigatorState>();
    var destroyed = false;
    var retried = false;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('home')),
      ),
    );
    final future = showShutdownFailureDialog(
      context: navigatorKey.currentContext,
      failure: StateError('save failed'),
      onRetry: () => retried = true,
      onForceDestroy: () async => destroyed = true,
    );
    await tester.pumpAndSettle();
    expect(find.text('尚未安全關閉'), findsOneWidget);
    await tester.tap(find.text('仍然關閉'));
    await tester.pumpAndSettle();
    await future;
    expect(destroyed, isTrue);
    expect(retried, isFalse);
  });
}
