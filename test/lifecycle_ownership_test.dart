import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/player_lifecycle.dart';
import 'package:watcher/lan_playback_leases.dart';

void main() {
  test(
    'failed progress save still disposes and retries only unfinished work',
    () async {
      var saves = 0, disposals = 0, releases = 0;
      final lifecycle = PlayerLifecycle(
        begin: () {},
        saveProgress: () async {
          if (++saves == 1) throw StateError('disk full');
        },
        pause: () async {},
        closePreparation: () async {},
        waitSettings: () async {},
        markStopped: () {},
        disposePlayer: () async {
          disposals++;
        },
        releaseSessions: () async {
          releases++;
        },
      );
      await expectLater(lifecycle.close(), throwsA(anything));
      expect(disposals, 1);
      expect(releases, 1);
      await lifecycle.close();
      expect(saves, 2);
      expect(disposals, 1);
      expect(releases, 1);
    },
  );
  test(
    'concurrent close waits for the same disposal before releasing sessions',
    () async {
      final disposed = Completer<void>();
      var releases = 0, disposals = 0;
      final lifecycle = PlayerLifecycle(
        begin: () {},
        saveProgress: () async {},
        pause: () async {},
        closePreparation: () async {},
        waitSettings: () async {},
        markStopped: () {},
        disposePlayer: () {
          disposals++;
          return disposed.future;
        },
        releaseSessions: () async {
          releases++;
        },
      );
      final first = lifecycle.close(), second = lifecycle.close();
      expect(identical(first, second), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(disposals, 1);
      expect(releases, 0);
      disposed.complete();
      await first;
      expect(releases, 1);
    },
  );
  test(
    'LAN release drains renewal and coalesces concurrent local close',
    () async {
      final renewal = Completer<void>();
      final events = <String>[];
      final leases = LanPlaybackLeases<Object>(
        isCurrent: (_) => true,
        renewRemote: (_, _) async {
          events.add('renew');
          await renewal.future;
          events.add('renewed');
        },
        closeLocal: (_) async {
          events.add('local-close');
        },
        releaseRemote: (_, _) async {
          events.add('remote-release');
        },
        onExternalFailure: (_) {},
      );
      leases.add('token', Object());
      final renewing = leases.renew();
      final first = leases.release('token'), second = leases.release('token');
      expect(identical(first, second), isTrue);
      await Future<void>.delayed(Duration.zero);
      expect(events, ['renew']);
      renewal.complete();
      await renewing;
      await first;
      expect(events, ['renew', 'renewed', 'local-close', 'remote-release']);
      await leases.renew();
      expect(events, hasLength(4));
      await leases.reset();
    },
  );
  test(
    'LAN local close is retryable and remote failure does not block cleanup',
    () async {
      var closes = 0, failures = 0;
      final leases = LanPlaybackLeases<Object>(
        isCurrent: (_) => true,
        renewRemote: (_, _) async {},
        closeLocal: (_) async {
          if (++closes == 1) throw StateError('local close failed');
        },
        releaseRemote: (_, _) async {
          throw StateError('offline peer');
        },
        onExternalFailure: (_) {
          failures++;
        },
      );
      leases.add('token', Object());
      await expectLater(leases.release('token'), throwsStateError);
      await leases.release('token');
      expect(closes, 2);
      expect(failures, 1);
      await leases.reset();
    },
  );
}
