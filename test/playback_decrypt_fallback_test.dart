import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'package:watcher/player_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fixtures.dart';

class DecryptFailPlayer extends NativePlayer {
  DecryptFailPlayer() : super(configuration: const PlayerConfiguration());
  final opened = <Media>[];
  final demuxerValues = <String>[];
  bool failedFirstOpen = false;

  @override
  Future<void> open(
    Playable playable, {
    bool play = true,
    bool synchronized = true,
  }) async {
    final media = playable as Media;
    opened.add(media);
    debugPrint('OPEN called: ${media.uri}');
    if (!failedFirstOpen && media.uri.contains('encrypted')) {
      failedFirstOpen = true;
      throw StateError('mpv decrypt open failed');
    }
    state = state.copyWith(
      position: Duration.zero,
      duration: const Duration(minutes: 2),
      playing: play,
      completed: false,
      buffering: false,
      width: 320,
      height: 180,
    );
    positionController.add(state.position);
    durationController.add(state.duration);
    playingController.add(play);
  }

  @override
  Future<void> stop({
    bool open = false,
    bool notify = true,
    bool synchronized = true,
  }) async {
    debugPrint('STOP called');
  }

  @override
  Future<void> setProperty(
    String property,
    String value, {
    bool waitForInitialization = true,
  }) async {
    if (property == 'demuxer-lavf-o') demuxerValues.add(value);
  }

  @override
  Future<void> setRate(double rate, {bool synchronized = true}) async {}

  @override
  Future<void> setVolume(double volume, {bool synchronized = true}) async {}

  @override
  Future<void> pause({bool synchronized = true}) async {}
}

class EncryptedRepository extends FixtureRepository {
  @override
  Future<PlaybackPlan> resolve(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) async => const PlaybackPlan(
    url: 'https://example.test/encrypted.mp4',
    session: 'hongguo-encrypted',
    decryptionKey: '00112233445566778899aabbccddeeff',
  );
}

void main() {
  MediaKit.ensureInitialized(
    libmpv: r'dist\windows\watcher-0.7.65-windows-x64\libmpv-2.dll',
  );
  testWidgets('encrypted open failure retries once without the decryption key', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    final repository = EncryptedRepository();
    final player = DecryptFailPlayer();
    final detail = await repository.detail(FixtureRepository.free);
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData.dark(),
        home: PlayerScreen(
          detail: detail,
          initialIndex: 0,
          repository: repository,
          store: store,
          playerFactory: () => Player(platformPlayer: player),
          videoBuilder: (controls) => controls,
        ),
      ),
    );
    for (var i = 0; i < 12; i++) {
      await tester.pump(const Duration(milliseconds: 10));
    }
    debugPrint(
      'TEXTS: ${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data).whereType<String>().join('|')}',
    );
    expect(player.opened.length, 2);
    expect(player.opened.first.uri, contains('encrypted'));
    expect(player.opened.last.uri, contains('encrypted'));
    expect(
      player.demuxerValues.first,
      contains('decryption_key=00112233445566778899aabbccddeeff'),
    );
    expect(player.demuxerValues.last, isNot(contains('decryption_key')));
    expect(player.demuxerValues.last, contains('strict=experimental'));
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 35));
    expect(tester.takeException(), isNull);
  });
}
