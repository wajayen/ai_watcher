import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/app_shutdown.dart';
import 'package:watcher/core_build_contract.dart';
import 'package:watcher/models.dart';
import 'package:watcher/playback_session_controller.dart';

void main() {
  test(
    'shutdown waits for earlier phases and retries only unfinished work',
    () async {
      final coordinator = ShutdownCoordinator();
      final events = <String>[];
      var attempts = 0;
      coordinator.register('native', 100, () async => events.add('native'));
      coordinator.register('player', 10, () async => events.add('player'));
      coordinator.register('media', 20, () async {
        events.add('media');
        if (++attempts == 1) throw StateError('synthetic storage failure');
      });
      await expectLater(coordinator.close(), throwsA(isA<CleanupFailures>()));
      expect(events, ['player', 'media']);
      expect(coordinator.active.value, isFalse);
      await coordinator.close();
      expect(events, ['player', 'media', 'media', 'native']);
    },
  );

  test('concurrent shutdown callers share the same drain', () async {
    final coordinator = ShutdownCoordinator();
    final gate = Completer<void>();
    var calls = 0;
    coordinator.register('player', 10, () async {
      calls++;
      await gate.future;
    });
    final first = coordinator.close();
    final second = coordinator.close();
    expect(identical(first, second), isTrue);
    gate.complete();
    await Future.wait([first, second]);
    expect(calls, 1);
  });

  test('failed session release retains ownership for retry', () async {
    final controller = PlaybackSessionController();
    const plan = PlaybackPlan(
      url: 'synthetic.mp4',
      local: true,
      session: 'local-read:synthetic',
    );
    controller.install(plan);
    await expectLater(
      controller.releaseCurrent(
        (_) async => throw StateError('synthetic release failure'),
      ),
      throwsStateError,
    );
    expect(controller.plan, same(plan));
    var releases = 0;
    await controller.releaseCurrent((_) async {
      releases++;
    });
    await controller.releaseCurrent((_) async {
      releases++;
    });
    expect(controller.plan, isNull);
    expect(releases, 1);
  });

  test(
    'build contract rejects each independently mismatched identity field',
    () {
      const contract = CoreBuildContract(
        version: '1.2.3',
        identity: 'synthetic-source',
        registry: 'synthetic-registry',
        allSources: true,
      );
      final valid = <String, dynamic>{
        'version': '1.2.3',
        'buildIdentity': 'synthetic-source',
        'sourceRegistry': 'synthetic-registry',
        'allSources': true,
      };
      contract.validate(valid);
      for (final field in valid.keys) {
        final changed = {
          ...valid,
          field: field == 'allSources' ? false : 'mismatched',
        };
        expect(() => contract.validate(changed), throwsA(isA<Exception>()));
        expect(
          () => contract.validate({...valid}..remove(field)),
          throwsA(isA<Exception>()),
        );
      }
    },
  );
}
