import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:watcher/player_tracks.dart';
import 'package:watcher/subtitle_import.dart';
import 'package:watcher/subtitle_appearance.dart';
import 'package:watcher/subtitle_timing.dart';

import 'player_fixtures.dart';

class TrackPlayer extends ScriptedPlayer {
  final selectedAudio = <AudioTrack>[];
  final selectedSubtitles = <SubtitleTrack>[];
  @override
  Future<void> setAudioTrack(AudioTrack value) async {
    selectedAudio.add(value);
    state = state.copyWith(track: state.track.copyWith(audio: value));
    trackController.add(state.track);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack value) async {
    selectedSubtitles.add(value);
    state = state.copyWith(track: state.track.copyWith(subtitle: value));
    trackController.add(state.track);
  }
}

void main() {
  const srt = '1\n00:00:01,000 --> 00:00:02,000\n合成字幕\n';
  test('subtitle import accepts UTF-8 and both UTF-16 byte orders', () {
    expect(decodeSubtitle(Uint8List.fromList(utf8.encode(srt))), srt);
    for (final endian in [Endian.little, Endian.big]) {
      final bytes = ByteData(2 + srt.length * 2)..setUint16(0, 0xfeff, endian);
      for (var i = 0; i < srt.length; i++) {
        bytes.setUint16(2 + i * 2, srt.codeUnitAt(i), endian);
      }
      expect(decodeSubtitle(bytes.buffer.asUint8List()), srt);
    }
  });
  test('invalid, oversized and incomplete subtitles are rejected', () {
    for (final bytes in [
      Uint8List(0),
      Uint8List(subtitleImportLimit + 1),
      Uint8List.fromList([0xff, 0xfe, 0x01]),
      Uint8List.fromList(utf8.encode('<html>not subtitles</html>')),
    ]) {
      expect(() => decodeSubtitle(bytes), throwsFormatException);
    }
  });
  test('external subtitle temporary storage has a session bound', () {
    final budget = SubtitleImportBudget();
    for (var i = 0; i < 16; i++) {
      budget.consume();
    }
    expect(budget.available, isFalse);
    expect(budget.consume, throwsStateError);
  });
  for (final television in [false, true]) {
    testWidgets(
      'track selection and stale media guard television=$television',
      (tester) async {
        final platform = TrackPlayer();
        platform.state = platform.state.copyWith(
          tracks: const Tracks(
            audio: [
              AudioTrack('1', '中文音軌', 'zh'),
              AudioTrack('2', 'English', 'en'),
            ],
            subtitle: [SubtitleTrack('1', '繁體中文', 'zh')],
          ),
        );
        var current = true;
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerTracksDialog(
              player: Player(platformPlayer: platform),
              isCurrent: () => current,
              importBudget: SubtitleImportBudget(),
              television: television,
            ),
          ),
        );
        await tester.tap(find.byKey(const ValueKey('audio-1')));
        await tester.pump();
        expect(platform.selectedAudio.single.id, '2');
        final subtitle = find.byKey(const ValueKey('subtitle-0'));
        await tester.ensureVisible(subtitle);
        await tester.tap(subtitle);
        await tester.pump();
        expect(platform.selectedSubtitles.single.id, '1');
        current = false;
        await tester.tap(subtitle);
        await tester.pump();
        expect(platform.selectedSubtitles, hasLength(1));
        await tester.pumpWidget(const SizedBox());
        await platform.dispose();
      },
    );
  }
  test('subtitle timing clamps to the allowed window and resets', () {
    final timing = SubtitleTiming();
    for (var i = 0; i < 30; i++) {
      timing.shift(1.5);
    }
    expect(timing.offsetSeconds, SubtitleTiming.limitSeconds);
    for (var i = 0; i < 40; i++) {
      timing.shift(-1.5);
    }
    expect(timing.offsetSeconds, -SubtitleTiming.limitSeconds);
    timing.reset();
    expect(timing.offsetSeconds, 0);
  });
  for (final television in [false, true]) {
    testWidgets(
      'subtitle timing buttons report shifts and resets television=$television',
      (tester) async {
        final platform = TrackPlayer();
        platform.state = platform.state.copyWith(
          tracks: const Tracks(
            subtitle: [SubtitleTrack('1', 'Subtitle', 'zh')],
          ),
        );
        final shifts = <double>[];
        var resets = 0;
        var current = true;
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerTracksDialog(
              player: Player(platformPlayer: platform),
              isCurrent: () => current,
              importBudget: SubtitleImportBudget(),
              subtitleOffsetSeconds: -1.5,
              onTimingShift: (delta) => shifts.add(delta),
              onTimingReset: () => resets++,
              television: television,
            ),
          ),
        );
        final texts = find
            .byType(Text)
            .evaluate()
            .map((e) => (e.widget as Text).data ?? '')
            .toList();
        expect(texts, contains('字幕校時'));
        expect(texts.any((s) => s.startsWith('字幕偏移 -1.5 秒')), isTrue);
        expect(find.textContaining('字幕偏移 -1.5 秒'), findsOneWidget);
        final advance = find.byKey(const ValueKey('timing-advance'));
        final delay = find.byKey(const ValueKey('timing-delay'));
        final reset = find.byKey(const ValueKey('timing-reset'));
        await tester.ensureVisible(advance);
        await tester.tap(advance);
        await tester.ensureVisible(delay);
        await tester.tap(delay);
        await tester.ensureVisible(reset);
        await tester.tap(reset);
        await tester.pump();
        expect(shifts, [-0.5, 0.5]);
        expect(resets, 1);
        current = false;
        current = false;
        await tester.pumpWidget(
          MaterialApp(
            home: PlayerTracksDialog(
              player: Player(platformPlayer: platform),
              isCurrent: () => current,
              importBudget: SubtitleImportBudget(),
              subtitleOffsetSeconds: -1.5,
              onTimingShift: (delta) => shifts.add(delta),
              onTimingReset: () => resets++,

              television: television,
            ),
          ),
        );
        await platform.dispose();
      },
    );
  }
  testWidgets('subtitle appearance sliders and color presets report changes', (
    tester,
  ) async {
    final platform = TrackPlayer();
    platform.state = platform.state.copyWith(
      tracks: const Tracks(subtitle: [SubtitleTrack('1', 'Subtitle', 'zh')]),
    );
    final appearance = SubtitleAppearance();
    var changed = 0;
    var current = true;
    Future<void> pump() async {
      await tester.pumpWidget(
        MaterialApp(
          home: PlayerTracksDialog(
            player: Player(platformPlayer: platform),
            isCurrent: () => current,
            importBudget: SubtitleImportBudget(),
            subtitleOffsetSeconds: 0,
            appearance: appearance,
            onAppearanceChanged: () => changed++,
          ),
        ),
      );
    }

    await pump();
    final texts = find
        .byType(Text)
        .evaluate()
        .map((e) => (e.widget as Text).data ?? '')
        .toList();
    expect(texts, contains('字幕外觀'));
    expect(texts.any((s) => s.startsWith('字體大小 ')), isTrue);
    final scaleSlider = find.descendant(
      of: find.byKey(const ValueKey('appearance-scale')),
      matching: find.byType(Slider),
    );
    await tester.ensureVisible(scaleSlider);
    await tester.drag(scaleSlider, const Offset(-160, 0));
    await tester.pump();
    expect(appearance.scale, isNot(SubtitleAppearance.minScale));
    final preset = find.byKey(const ValueKey('appearance-color-0xFFFFF2C4'));
    await tester.ensureVisible(preset);
    await tester.tap(preset);
    await tester.pump();
    expect(appearance.color, 0xFFFFF2C4);
    expect(changed, greaterThanOrEqualTo(2));

    current = false;
    await pump();
    final before = changed;
    await tester.drag(scaleSlider, const Offset(160, 0));
    await tester.pump();
    expect(changed, before);
    await platform.dispose();
  });

  testWidgets('television opens with an actionable keyboard focus', (
    tester,
  ) async {
    final platform = TrackPlayer();
    await tester.pumpWidget(
      MaterialApp(
        home: PlayerTracksDialog(
          player: Player(platformPlayer: platform),
          isCurrent: () => true,
          importBudget: SubtitleImportBudget(),
          television: true,
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(platform.selectedAudio.single.id, 'auto');
    await tester.pumpWidget(const SizedBox());
    await platform.dispose();
  });
}
