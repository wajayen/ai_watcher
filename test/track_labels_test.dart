import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:watcher/player_tracks.dart';
import 'package:watcher/remote_widgets.dart';
import 'package:watcher/subtitle_import.dart';

import 'player_tracks_test.dart' show TrackPlayer;
import 'remote_test_helpers.dart';

void main() {
  for (final scale in [1.0, 2.0]) {
    testWidgets('long TV tracks fit and remain selectable at scale $scale', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final semantics = tester.ensureSemantics();
      try {
        final platform = TrackPlayer();
        final title = '合成音軌標題' * 10;
        platform.state = platform.state.copyWith(
          tracks: Tracks(
            audio: [AudioTrack('1', title, 'zh')],
            subtitle: [SubtitleTrack('1', title, 'zh')],
          ),
        );
        await tester.pumpWidget(
          televisionHost(
            child: MediaQuery(
              data: MediaQueryData(
                size: const Size(1280, 720),
                textScaler: TextScaler.linear(scale),
              ),
              child: PlayerTracksDialog(
                player: Player(platformPlayer: platform),
                isCurrent: () => true,
                importBudget: SubtitleImportBudget(),
                television: true,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        final audio = find.byKey(const ValueKey('audio-0'));
        expect(find.bySemanticsLabel('$title · zh'), findsWidgets);
        focusRemote(tester, audio);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(platform.selectedAudio.single.id, '1');
        final subtitle = find.byKey(const ValueKey('subtitle-0'));
        await tester.ensureVisible(subtitle);
        focusRemote(tester, subtitle);
        await tester.pumpAndSettle();
        await tester.sendKeyEvent(LogicalKeyboardKey.select);
        await tester.pumpAndSettle();
        expect(platform.selectedSubtitles.single.id, '1');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
        await platform.dispose();
      } finally {
        semantics.dispose();
      }
    });
  }
  testWidgets('remote buttons also fit unbounded rows and wraps', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              Row(
                children: [
                  RemoteButton(
                    label: '短標題',
                    icon: Icons.play_arrow,
                    onPressed: () {},
                  ),
                ],
              ),
              Wrap(
                children: [RemoteButton(label: '短標題', onPressed: () {})],
              ),
            ],
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
  });
}
