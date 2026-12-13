import 'dart:async';
import 'dart:collection';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_network_recovery_test.dart'
    show NetworkRepository, NetworkController;
import 'downloaded_playback_priority_test.dart' show localPlan, lanPlan;

class HandoffRepository extends NetworkRepository {
  HandoffRepository(this.local);
  final bool local;
  final events = Queue<Map<String, dynamic>>();
  final replies = <String, Completer<Map<String, dynamic>>>{};
  final released = <String>[];
  int sequence = 0, onlineCalls = 0;
  @override
  bool get supportsDownloads => true;
  @override
  Future<List<DownloadJob>> downloads() async => local
      ? [
          DownloadJob(
            id: 'cached',
            drama: FixtureRepository.free,
            episode: Episode({
              'id': '1',
              'title': '第一集',
              'currentEpisode': 1,
            }, 1),
            state: 'completed',
          ),
        ]
      : [];
  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async {
    expect(episode.id, '1');
    return local ? localPlan : null;
  }

  @override
  Future<PlaybackPlan?> downloadedPlayback(Drama drama, Episode episode) async {
    expect(drama.id, FixtureRepository.free.id);
    expect(episode.id, '1');
    return local ? null : lanPlan;
  }

  @override
  Future<DramaDetail> detail(Drama drama) async {
    onlineCalls++;
    throw StateError('website is unavailable');
  }

  @override
  Future<void> release(String session) async {
    released.add(session);
  }

  Future<Map<String, dynamic>> ask(String path, Map<String, dynamic> payload) {
    final id = 'event-${sequence++}';
    final result = Completer<Map<String, dynamic>>();
    replies[id] = result;
    events.add({
      'id': id,
      'path': path,
      'peerId': 'e' * 32,
      'pin': 'f' * 64,
      'payload': payload,
    });
    return result.future.timeout(const Duration(seconds: 3));
  }

  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'poll' && events.isNotEmpty) {
      return {'event': events.removeFirst()};
    }
    if (command == 'respond') {
      final result = replies.remove(data['eventId']);
      if (result != null) {
        if ((data['error'] as String).isNotEmpty) {
          result.completeError(StateError(data['error']));
        } else {
          result.complete(Map<String, dynamic>.from(data['payload'] as Map));
        }
      }
      return {};
    }
    return super.lan(command, data);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final local in [true, false]) {
    test(
      'handoff prepares downloaded media without website access local=$local',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = LocalStore.forTesting(
          await SharedPreferences.getInstance(),
        );
        await store.saveLanSettings({'enabled': true});
        final repository = HandoffRepository(local);
        final controller = NetworkController(repository, store);
        try {
          await controller.ensureEnabled();
          controller.connection = LanConnection(
            peer: LanPeer(
              id: 'e' * 32,
              name: 'Synthetic',
              pin: 'f' * 64,
              kind: 'computer',
              port: 40001,
            ),
            address: '192.168.1.2:40001',
            token: 'c' * 32,
            account: 'synthetic',
            user: 'synthetic',
            sources: {'hongguo'},
            autoSync: false,
            mediaTransport: 2,
          );
          controller.openPlayback = (_) async {};
          final id = 'a' * 32;
          var status = await repository.ask('play/prepare', {
            'id': id,
            'intent': LanPlaybackIntent(
              drama: FixtureRepository.free,
              episodeID: '1',
              episode: 1,
              position: 0,
            ).toJson(),
          });
          for (var i = 0; i < 20 && status['state'] == 'preparing'; i++) {
            status = await repository.ask('play/status', {'id': id});
          }
          expect(status['state'], 'prepared', reason: '$status');
          expect(repository.onlineCalls, 0);
        } finally {
          await controller.close();
          controller.dispose();
        }
        expect(repository.released, [
          local ? localPlan.session : lanPlan.session,
        ]);
      },
    );
  }
}
