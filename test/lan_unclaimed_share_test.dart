import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_downloaded_handoff_test.dart' show HandoffRepository;
import 'lan_network_recovery_test.dart' show NetworkController;

class ShareReplyRepository extends HandoffRepository {
  ShareReplyRepository(this.file, this.accepted) : super(true);
  final String file;
  final bool? accepted;
  final releasedDone = Completer<void>();
  int published = 0, unpublished = 0;
  @override
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async =>
      PlaybackPlan(url: file, local: true, session: 'shared-local');
  @override
  Future<void> release(String session) async {
    await super.release(session);
    if (!releasedDone.isCompleted) releasedDone.complete();
  }

  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'mediaPublish') published++;
    if (command == 'mediaUnpublish') unpublished++;
    final result = await super.lan(command, data);
    if (command == 'poll' && result['event'] is Map) {
      return {
        'event': {...(result['event'] as Map), 'host': '127.0.0.1'},
      };
    }
    if (command == 'respond' && accepted == null) {
      throw StateError('response outcome unknown');
    }
    return command == 'respond' ? {'accepted': accepted} : result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final accepted in <bool?>[false, true, null]) {
    test(
      'share response acknowledgement controls immediate lease reclamation: $accepted',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = LocalStore.forTesting(
          await SharedPreferences.getInstance(),
        );
        await store.saveLanSettings({'enabled': true});
        final directory = await Directory.systemTemp.createTemp(
          'watcher-share-ack-',
        );
        final file = await File(
          '${directory.path}/1.mp4',
        ).writeAsBytes(List.filled(36, 0));
        final repository = ShareReplyRepository(file.path, accepted);
        final link = NetworkController(repository, store);
        try {
          await link.ensureEnabled();
          link.connection = LanConnection(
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
          final result = await repository.ask('media/prepare', {
            'intent': LanPlaybackIntent(
              drama: FixtureRepository.free,
              episodeID: '1',
              episode: 1,
              position: 0,
            ).toJson(),
          });
          expect(result['found'], isTrue);
          expect(repository.published, 1);
          if (accepted == false) {
            await repository.releasedDone.future.timeout(
              const Duration(seconds: 1),
            );
          }
          expect(repository.released.length, accepted == false ? 1 : 0);
        } finally {
          await link.close();
          link.dispose();
          store.dispose();
          await directory.delete(recursive: true);
        }
        expect(repository.released, ['shared-local']);
        expect(repository.unpublished, accepted == false ? 1 : 0);
        expect(repository.generation, isEmpty);
      },
    );
  }
}
