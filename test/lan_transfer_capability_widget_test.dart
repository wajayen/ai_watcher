import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_file_transfer_button.dart';
import 'package:watcher/lan_season_transfer_button.dart';
import 'fixtures.dart';
import 'lan_season_transfer_test.dart'
    show SeasonRepository, controller, seasonJob;

void main() {
  for (final protocol in [0, 1, 2]) {
    testWidgets('single and season transfer menus support protocol $protocol', (
      tester,
    ) async {
      final link = (await tester.runAsync(
        () => controller(SeasonRepository(), fileTransfer: protocol),
      ))!;
      try {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Row(
                children: [
                  LanFileTransferButton(link: link, job: seasonJob(1)),
                  LanSeasonTransferButton(
                    link: link,
                    drama: FixtureRepository.free,
                  ),
                ],
              ),
            ),
          ),
        );
        final menus = tester.widgetList<PopupMenuButton<bool>>(
          find.byType(PopupMenuButton<bool>),
        );
        expect(menus, hasLength(2));
        expect(menus.every((menu) => menu.enabled), protocol >= 1);
        await tester.tap(find.byIcon(Icons.drive_file_move_outline));
        await tester.pumpAndSettle();
        expect(
          find.text('複製到本機'),
          protocol >= 1 ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('搬移到本機'),
          protocol >= 1 ? findsOneWidget : findsNothing,
        );
      } finally {
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.runAsync(() => link.close());
        link.dispose();
      }
    });
  }
}
