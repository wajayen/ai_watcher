import 'dart:async';

import 'package:duanju_app/search_input.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
    'search suggestions debounce, highlight, select and suppress stale results',
    (tester) async {
      final controller = TextEditingController();
      final calls = <String>[], searches = <String>[];
      final first = Completer<List<String>>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: const EdgeInsets.all(20),
              child: SearchInput(
                controller: controller,
                hint: '搜尋',
                onSearch: searches.add,
                suggestions: (query) async {
                  calls.add(query);
                  return query == '永' ? first.future : ['永世長青'];
                },
              ),
            ),
          ),
        ),
      );
      await tester.enterText(find.byType(TextField), '永');
      await tester.pump(const Duration(milliseconds: 299));
      expect(calls, isEmpty);
      await tester.pump(const Duration(milliseconds: 1));
      expect(calls, ['永']);
      await tester.enterText(find.byType(TextField), '永世');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pump();
      first.complete(['舊候選']);
      await tester.pumpAndSettle();
      expect(find.text('舊候選'), findsNothing);
      final item = find.byKey(const ValueKey('search-suggestion-0'));
      expect(item, findsOneWidget);
      final text = tester.widget<Text>(
        find.descendant(of: item, matching: find.byType(Text)).first,
      );
      expect(text.textSpan!.toPlainText(), '永世長青');
      await tester.tap(item);
      await tester.pumpAndSettle();
      expect(searches, ['永世長青']);
      expect(controller.text, '永世長青');
      expect(item, findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
      controller.dispose();
    },
  );

  testWidgets('suggestion failure still allows a manual search and clearing', (
    tester,
  ) async {
    final controller = TextEditingController();
    final searches = <String>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SearchInput(
            controller: controller,
            hint: '搜尋',
            onSearch: searches.add,
            suggestions: (_) async => throw StateError('offline'),
          ),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '重生');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('搜尋'));
    expect(searches, ['重生']);
    await tester.tap(find.byTooltip('清空搜尋'));
    await tester.pumpAndSettle();
    expect(controller.text, isEmpty);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    controller.dispose();
  });
}
