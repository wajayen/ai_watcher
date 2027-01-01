import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:watcher/player_interactions.dart';

import 'player_fixtures.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late ScriptedPlayer player;
  late PlayerInteractions interactions;
  final seeks = <Duration>[];
  final episodes = <int>[];
  final brightnessCalls = <double>[];

  setUp(() {
    player = ScriptedPlayer();
    player.state = player.state.copyWith(duration: const Duration(minutes: 2));
    seeks.clear();
    episodes.clear();
    brightnessCalls.clear();
    interactions = PlayerInteractions(
      player: Player(platformPlayer: player),
      available: () => true,
      baseSpeed: () => 1,
      onTogglePlayback: () {},
      onFullscreen: () {},
      onEpisode: (direction) {
        episodes.add(direction);
        return '下一集';
      },
      onSeek: (target) async => seeks.add(target),
    );
  });

  tearDown(() => interactions.dispose());

  PointerDownEvent down(Offset local) => PointerDownEvent(
    pointer: 1,
    position: local,
    timeStamp: Duration.zero,
    buttons: kPrimaryButton,
    kind: PointerDeviceKind.touch,
  );

  PointerMoveEvent move(Offset local, Duration stamp) => PointerMoveEvent(
    pointer: 1,
    position: local,
    delta: local,
    timeStamp: stamp,
  );

  PointerUpEvent up(Offset local, Duration stamp) =>
      PointerUpEvent(pointer: 1, position: local, timeStamp: stamp);

  test('橫向拖移顯示快進預覽並於放開時 seek', () {
    interactions.pointerDown(
      down(const Offset(50, 150)),
      swipeEnabled: false,
      height: 300,
      width: 400,
    );
    interactions.pointerMove(
      move(const Offset(250, 160), const Duration(milliseconds: 300)),
    );
    expect(interactions.feedback, contains('快進至'));
    interactions.pointerUp(
      up(const Offset(250, 160), const Duration(milliseconds: 400)),
    );
    expect(seeks.single, const Duration(seconds: 90));
    expect(interactions.feedback, '快進至 1:30');
  });

  test('左半屏垂直拖移調整亮度', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('duanju/device'), (
          call,
        ) async {
          brightnessCalls.add(
            (call.arguments as Map<Object?, Object?>)['percent'] as double,
          );
          return null;
        });
    interactions.pointerDown(
      down(const Offset(80, 250)),
      swipeEnabled: true,
      height: 300,
      width: 400,
    );
    interactions.pointerMove(
      move(const Offset(90, 50), const Duration(milliseconds: 200)),
    );
    expect(interactions.feedback, '亮度 33%');
    interactions.pointerUp(
      up(const Offset(90, 50), const Duration(milliseconds: 300)),
    );
    expect(brightnessCalls.single, closeTo(33.333, 0.5));
    expect(interactions.feedback, '亮度 33%');
  });

  test('右半屏垂直拖移調整音量且快速滑動切集', () {
    interactions.pointerDown(
      down(const Offset(300, 250)),
      swipeEnabled: true,
      height: 300,
      width: 400,
    );
    interactions.pointerMove(
      move(const Offset(310, 100), const Duration(milliseconds: 200)),
    );
    expect(player.state.volume, 50);
    expect(interactions.feedback, '音量 50%');
    interactions.pointerUp(
      up(const Offset(310, 100), const Duration(milliseconds: 300)),
    );
    expect(episodes.single, 1);
  });

  test('左半屏快速垂直拖移只調亮度不切集', () {
    interactions.pointerDown(
      down(const Offset(80, 250)),
      swipeEnabled: true,
      height: 300,
      width: 400,
    );
    interactions.pointerMove(
      move(const Offset(90, 50), const Duration(milliseconds: 100)),
    );
    interactions.pointerUp(
      up(const Offset(90, 50), const Duration(milliseconds: 200)),
    );
    expect(episodes, isEmpty);
    expect(interactions.feedback, contains('亮度'));
  });
}
