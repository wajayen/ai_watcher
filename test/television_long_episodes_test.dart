import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/models.dart';
import 'package:watcher/television_controls.dart';

import 'remote_test_helpers.dart';

void main() {
  for (final duplicate in [false, true]) {
    testWidgets(
      'remote selects correct entry in ${duplicate ? 'duplicate-number' : '10000-episode'} dialog',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final episodes = List.generate(
          duplicate ? 2 : 10000,
          (i) => Episode({
            'id': 'synthetic-$i',
            'currentEpisode': duplicate ? 1 : i + 1,
          }, duplicate ? 1 : i + 1),
        );
        final initial = duplicate ? 0 : 9990;
        int? selected;
        await tester.pumpWidget(
          televisionHost(
            child: Scaffold(
              body: Builder(
                builder: (context) => TextButton(
                  onPressed: () async {
                    selected = await showDialog<int>(
                      context: context,
                      builder: (_) => TelevisionEpisodeDialog(
                        episodes: episodes,
                        currentIndex: initial,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();
        expect(
          FocusManager.instance.primaryFocus?.debugLabel,
          duplicate ? 'remote-1:0' : 'remote-9991',
        );
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(selected, initial + 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }
}
