import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'package:watcher/models.dart';
import 'fixtures.dart';
import 'lan_network_recovery_test.dart'
    show NetworkRepository, NetworkController;

class FileTransferRepository extends NetworkRepository {
  final calls = <String>[];
  String state = 'completed';
  bool refuseDelete = false;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'mediaOpen') {
      return {'url': 'http://127.0.0.1:4321/gateway/1.mp4'};
    }
    if (command == 'request') {
      final path = data['path'];
      calls.add('$path');
      if (path == 'media/transfer/prepare') {
        return {
          'found': true,
          'secure': true,
          'token': 'a' * 32,
          'file': '1.mp4',
          'digest': 'b' * 64,
          'size': 36,
        };
      }
      if (path == 'media/transfer/commit') {
        if (refuseDelete) throw StateError('source changed');
        return {'removed': true};
      }
      return {};
    }
    return super.lan(command, data);
  }

  @override
  Future<Map<String, dynamic>> downloadTransfer(
    String command, {
    String id = '',
    DownloadJob? job,
    Map<String, dynamic> transfer = const {},
  }) async {
    calls.add(command);
    if (command == 'begin') return {'id': 'received'};
    return {'state': state, 'bytes': 36, 'total': 36};
  }

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    calls.add(command);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['copy', 'move', 'failed', 'source-changed']) {
    test('LAN file transfer preserves safe ordering: $mode', () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      await store.saveLanSettings({'enabled': true});
      final repository = FileTransferRepository();
      final link = NetworkController(repository, store);
      try {
        await link.ensureEnabled();
        link.connection = LanConnection(
          peer: LanPeer(
            id: 'e' * 32,
            name: 'Synthetic peer',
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
          fileTransfer: 1,
        );
        final job = DownloadJob(
          id: 'remote',
          drama: FixtureRepository.free,
          episode: Episode({'id': '1', 'title': '第一集', 'currentEpisode': 1}, 1),
          state: 'completed',
        );
        repository.state = mode == 'failed' ? 'failed' : 'completed';
        repository.refuseDelete = mode == 'source-changed';
        final progress = <int>[];
        final work = link.receiveCompletedFile(
          job,
          move: mode != 'copy',
          onProgress: (bytes, total) => progress.add(bytes),
          cancelled: () => false,
        );
        if (mode == 'failed') {
          await expectLater(work, throwsStateError);
          expect(repository.calls, contains('pause'));
          expect(repository.calls, isNot(contains('media/transfer/commit')));
        } else {
          final message = await work;
          expect(
            message,
            contains(
              mode == 'copy'
                  ? '複製完成'
                  : mode == 'move'
                  ? '搬移完成'
                  : '來源刪除未確認',
            ),
          );
          expect(progress, [36]);
          if (mode == 'copy') {
            expect(repository.calls, isNot(contains('media/transfer/commit')));
          } else {
            expect(
              repository.calls.indexOf('status'),
              lessThan(repository.calls.indexOf('media/transfer/commit')),
            );
          }
        }
      } finally {
        await link.close();
        link.dispose();
      }
    });
  }
}
