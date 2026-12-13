import 'package:watcher/cast_tracks.dart';
import 'dart:io';
import 'dart:async';
import 'package:dart_cast/dart_cast.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/core_bridge.dart';
import 'package:watcher/models.dart';
import 'package:watcher/cast_controller.dart';
import 'package:watcher/cast_playback_coordinator.dart';
import 'package:watcher/playback_loader.dart';
import 'fixtures.dart';

const localPlan = PlaybackPlan(
  url: 'synthetic.mp4',
  local: true,
  session: 'local-read:synthetic',
);
const lanPlan = PlaybackPlan(
  url: 'http://127.0.0.1:4321/synthetic.mp4',
  origin: PlaybackOrigin.lan,
  peerID: 'synthetic-peer',
  session: 'lan-media:synthetic',
);
const onlinePlan = PlaybackPlan(
  url: 'https://example.test/synthetic.mp4',
  session: 'online',
);
Episode get episode => Episode({
  'id': 'requested-chapter',
  'title': '第 2 集',
  'currentEpisode': 2,
}, 2);

class PriorityRepository extends NativeRepository {
  PlaybackPlan? local, shared;
  AppFailure? localError;
  bool allowed = true;
  Completer<PlaybackPlan?>? delayed;
  final calls = <String>[];
  final released = <String>[];
  @override
  bool get canUseDownloadedPlayback => allowed;
  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode value) async {
    expect(drama.id, FixtureRepository.free.id);
    expect(value.id, episode.id);
    calls.add('local');
    if (localError != null) throw localError!;
    return local;
  }

  @override
  Future<PlaybackPlan?> downloadedPlayback(Drama drama, Episode value) async {
    expect(drama.id, FixtureRepository.free.id);
    expect(value.id, episode.id);
    calls.add('lan');
    return delayed == null ? shared : await delayed!.future;
  }

  @override
  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode value, {
    int quality = 0,
  }) async {
    calls.add('online:$quality');
    return onlinePlan;
  }

  @override
  Future<PlaybackPlan> fallback(PlaybackPlan current) async {
    calls.add('fallback');
    return onlinePlan;
  }

  @override
  Future<void> cancelPlayback() async {}
  @override
  Future<void> release(String session) async {
    released.add(session);
  }
}

class RecordingCast implements CastController {
  PlaybackPlan? selected;
  CastTrackSelection? selectedTracks;
  bool fail = false;
  @override
  Future<void> cast(
    CastDevice device,
    PlaybackPlan plan, {
    required String title,
    required Duration position,
    required Duration duration,
    CastTrackSelection tracks = const CastTrackSelection(),
  }) async {
    selected = plan;
    selectedTracks = tracks;
    if (fail) throw StateError('synthetic cast failure');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<PlaybackPlan> cast(
  PriorityRepository repository,
  RecordingCast controller,
  PlaybackPlan plan, {
  CastTrackSelection tracks = const CastTrackSelection(),
}) => CastPlaybackCoordinator(repository, controller).play(
  device: CastDevice(
    id: 'synthetic',
    name: 'Synthetic',
    protocol: CastProtocol.chromecast,
    address: InternetAddress('192.168.1.2'),
    port: 8009,
  ),
  plan: plan,
  tracks: tracks,
  drama: FixtureRepository.free,
  episode: episode,
  position: Duration.zero,
  fallbackDuration: const Duration(minutes: 2),
);

void main() {
  test(
    'casting forwards selected tracks when promoting an online plan to a download',
    () async {
      final repository = PriorityRepository()..local = localPlan;
      final controller = RecordingCast();
      const tracks = CastTrackSelection(
        sourceSession: 'online',
        audio: CastTrackChoice(1, language: 'jpn'),
      );
      await cast(repository, controller, onlinePlan, tracks: tracks);
      expect(controller.selected, same(localPlan));
      expect(controller.selectedTracks, same(tracks));
    },
  );
  test('normal playback uses local before LAN or online', () async {
    final repository = PriorityRepository()
      ..local = localPlan
      ..shared = lanPlan;
    expect(
      await repository.resolve(FixtureRepository.free, episode),
      same(localPlan),
    );
    expect(repository.calls, ['local']);
  });
  test(
    'normal playback checks LAN before online when local is missing',
    () async {
      final repository = PriorityRepository()..shared = lanPlan;
      expect(
        await repository.resolve(FixtureRepository.free, episode),
        same(lanPlan),
      );
      expect(repository.calls, ['local', 'lan']);
    },
  );
  test(
    'missing downloads falls back online and keeps requested quality',
    () async {
      final repository = PriorityRepository();
      expect(
        await repository.resolve(
          FixtureRepository.free,
          episode,
          quality: 1080,
        ),
        same(onlinePlan),
      );
      expect(repository.calls, ['local', 'lan', 'online:1080']);
    },
  );
  test('unusable local media falls back to LAN', () async {
    final repository = PriorityRepository()
      ..localError = AppFailure('missing file', code: 'local_media')
      ..shared = lanPlan;
    expect(
      await repository.resolve(FixtureRepository.free, episode),
      same(lanPlan),
    );
    expect(repository.calls, ['local', 'lan']);
  });
  test('online-only permission skips both downloaded sources', () async {
    final repository = PriorityRepository()
      ..allowed = false
      ..local = localPlan
      ..shared = lanPlan;
    expect(
      await repository.resolve(FixtureRepository.free, episode),
      same(onlinePlan),
    );
    expect(repository.calls, ['online:0']);
  });
  test('permission errors are not hidden by downloaded fallback', () async {
    final repository = PriorityRepository()
      ..localError = AppFailure('profile changed', code: 'forbidden')
      ..shared = lanPlan;
    await expectLater(
      repository.resolve(FixtureRepository.free, episode),
      throwsA(isA<AppFailure>()),
    );
    expect(repository.calls, ['local']);
  });
  for (final local in [true, false]) {
    test('preload uses downloaded media local=$local', () async {
      final repository = PriorityRepository()
        ..local = local ? localPlan : null
        ..shared = lanPlan;
      expect(
        await repository.preload(FixtureRepository.free, episode),
        same(local ? localPlan : lanPlan),
      );
      expect(repository.calls, local ? ['local'] : ['local', 'lan']);
    });
    test('casting rechecks downloaded media local=$local', () async {
      final repository = PriorityRepository()
        ..local = local ? localPlan : null
        ..shared = lanPlan;
      final target = RecordingCast();
      expect(
        await cast(repository, target, onlinePlan),
        same(local ? localPlan : lanPlan),
      );
      expect(target.selected, same(local ? localPlan : lanPlan));
      expect(repository.released, ['online']);
    });
  }
  test(
    'casting keeps online plan when no downloaded file is available',
    () async {
      final repository = PriorityRepository();
      final target = RecordingCast();
      expect(await cast(repository, target, onlinePlan), same(onlinePlan));
      expect(repository.calls, ['local', 'lan']);
      expect(repository.released, isEmpty);
    },
  );
  test(
    'casting reuses an active LAN lease without opening another one',
    () async {
      final repository = PriorityRepository()..shared = lanPlan;
      final target = RecordingCast();
      expect(await cast(repository, target, lanPlan), same(lanPlan));
      expect(repository.calls, ['local']);
      expect(repository.released, isEmpty);
    },
  );
  test('casting reuses local plan without a second local read lease', () async {
    final repository = PriorityRepository()..local = localPlan;
    final target = RecordingCast();
    expect(await cast(repository, target, localPlan), same(localPlan));
    expect(repository.calls, isEmpty);
    expect(repository.released, isEmpty);
  });
  test(
    'casting promotes active LAN playback to a newly available local file',
    () async {
      final repository = PriorityRepository()..local = localPlan;
      final target = RecordingCast();
      expect(await cast(repository, target, lanPlan), same(localPlan));
      expect(repository.calls, ['local']);
      expect(repository.released, ['lan-media:synthetic']);
    },
  );
  test(
    'failed casting releases new LAN lease while retaining original plan',
    () async {
      final repository = PriorityRepository()..shared = lanPlan;
      final target = RecordingCast()..fail = true;
      await expectLater(cast(repository, target, onlinePlan), throwsStateError);
      expect(repository.released, ['lan-media:synthetic']);
    },
  );
  test('downloaded casting cannot bypass revoked permission', () async {
    final repository = PriorityRepository()..allowed = false;
    final target = RecordingCast();
    await expectLater(
      cast(repository, target, localPlan),
      throwsA(isA<AppFailure>()),
    );
    expect(target.selected, isNull);
  });
  test('late LAN lookup is released without casting a stale episode', () async {
    final repository = PriorityRepository()
      ..delayed = Completer<PlaybackPlan?>();
    final target = RecordingCast();
    var current = true;
    final pending = CastPlaybackCoordinator(repository, target).play(
      device: CastDevice(
        id: 'synthetic',
        name: 'Synthetic',
        protocol: CastProtocol.chromecast,
        address: InternetAddress('192.168.1.2'),
        port: 8009,
      ),
      plan: onlinePlan,
      drama: FixtureRepository.free,
      episode: episode,
      position: Duration.zero,
      fallbackDuration: Duration.zero,
      isCurrent: () => current,
    );
    await Future<void>.delayed(Duration.zero);
    current = false;
    repository.delayed!.complete(lanPlan);
    await expectLater(pending, throwsStateError);
    expect(target.selected, isNull);
    expect(repository.released, ['lan-media:synthetic']);
  });
  test(
    'using a warmed online plan rechecks newly downloaded local files',
    () async {
      final repository = PriorityRepository()..local = localPlan;
      final loader = PlaybackLoader(repository);
      expect(
        await loader.use(
          onlinePlan,
          drama: FixtureRepository.free,
          episode: episode,
        ),
        same(localPlan),
      );
      expect(repository.released, ['online']);
      await loader.close();
    },
  );
  test(
    'explicit online playback bypasses downloaded preference for warmed media',
    () async {
      final repository = PriorityRepository()..local = localPlan;
      final loader = PlaybackLoader(repository);
      expect(
        await loader.use(
          onlinePlan,
          drama: FixtureRepository.free,
          episode: episode,
          online: true,
        ),
        same(onlinePlan),
      );
      expect(repository.calls, isEmpty);
      expect(repository.released, isEmpty);
      await loader.close();
    },
  );
  test(
    'cancelled warmed lookup releases both old and late downloaded leases',
    () async {
      final repository = PriorityRepository()
        ..delayed = Completer<PlaybackPlan?>();
      final loader = PlaybackLoader(repository);
      final work = loader.use(
        onlinePlan,
        drama: FixtureRepository.free,
        episode: episode,
      );
      await Future<void>.delayed(Duration.zero);
      await loader.close();
      repository.delayed!.complete(lanPlan);
      expect(await work, isNull);
      expect(repository.released, ['online', 'lan-media:synthetic']);
    },
  );
  test('alternate-route retry first checks newly downloaded files', () async {
    final repository = PriorityRepository()..shared = lanPlan;
    final loader = PlaybackLoader(repository);
    expect(
      await loader.fallback(
        onlinePlan,
        drama: FixtureRepository.free,
        episode: episode,
      ),
      same(lanPlan),
    );
    expect(repository.calls, ['local', 'lan']);
    await loader.close();
  });
  test(
    'alternate-route retry falls back online when no download exists',
    () async {
      final repository = PriorityRepository();
      final loader = PlaybackLoader(repository);
      expect(
        await loader.fallback(
          onlinePlan,
          drama: FixtureRepository.free,
          episode: episode,
        ),
        same(onlinePlan),
      );
      expect(repository.calls, ['local', 'lan', 'fallback']);
      await loader.close();
    },
  );
  for (final local in [true, false]) {
    test(
      'native handoff preparation uses downloaded media local=$local',
      () async {
        final repository = PriorityRepository()
          ..local = local ? localPlan : null
          ..shared = lanPlan;
        expect(
          await repository.prepareHandoff(FixtureRepository.free, episode),
          same(local ? localPlan : lanPlan),
        );
        expect(repository.calls, local ? ['local'] : ['local', 'lan']);
      },
    );
  }
}
