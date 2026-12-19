import 'dart:async';
import 'dart:io';
import 'package:dart_cast/dart_cast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/cast_controller.dart';
import 'package:watcher/models.dart';

class _LateSession implements CastSession {
  bool adopted = false;
  bool disconnected = false;

  @override
  void updatePosition(Duration position) {
    adopted = true;
    throw StateError('stale session was adopted');
  }

  @override
  Future<void> disconnect() async {
    disconnected = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test(
    'stopping during connection discards late sessions without adopting them',
    () async {
      final claimed = Completer<void>();
      final reply = Completer<CastSession>();
      final controller = CastController.withConnector((_) {
        claimed.complete();
        return reply.future;
      });
      addTearDown(controller.dispose);
      final session = _LateSession();
      final casting = controller.cast(
        CastDevice(
          id: 'synthetic',
          name: 'Synthetic cast',
          protocol: CastProtocol.chromecast,
          address: InternetAddress.loopbackIPv4,
          port: 8009,
        ),
        const PlaybackPlan(url: 'http://127.0.0.1/fixture.mp4'),
        title: 'fixture',
        position: Duration.zero,
        duration: Duration.zero,
      );
      final interrupted = expectLater(casting, throwsStateError);
      await claimed.future.timeout(const Duration(seconds: 3));
      await controller.stop();
      reply.complete(session);
      await interrupted;
      expect(session.adopted, isFalse);
      expect(session.disconnected, isTrue);
      expect(controller.phase, CastPhase.idle);
      expect(controller.isCasting, isFalse);
      expect(controller.playbackError, isNull);
    },
  );
}
