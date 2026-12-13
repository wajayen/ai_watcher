import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_controller.dart';
import 'lan_season_transfer_test.dart'
    show SeasonRepository, controller, seasonJob;

class AsyncRepository extends SeasonRepository {
  bool cancel = false, failVerify = false;
  int polls = 0;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'request') {
      final path = data['path'];
      if (path == 'media/transfer/prepare') {
        calls.add('$path');
        return {
          'token': 'a' * 32,
          'secure': true,
          'file': '1.mp4',
          'operation': '1' * 32,
        };
      }
      if (path == 'media/transfer/verify') {
        calls.add('$path');
        return {'operation': '2' * 32};
      }
      if (path == 'media/transfer/status') {
        calls.add('$path');
        polls++;
        if (failVerify && (data['payload'] as Map)['verify'] == true) {
          throw StateError('changed');
        }
        return {
          'state': cancel || polls == 1 ? 'preparing' : 'completed',
          'bytes': polls == 1 ? 12 : 36,
          'total': 36,
          'size': 36,
          'digest': 'b' * 64,
          'version': '1',
          'id': 'remote',
        };
      }
    }
    return super.lan(command, data);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['copy', 'move', 'cancel', 'verify-failed']) {
    test('asynchronous source preparation: $mode', () async {
      final repo = AsyncRepository()
        ..cancel = mode == 'cancel'
        ..failVerify = mode == 'verify-failed';
      final link = await controller(repo, fileTransfer: 2);
      final phases = <String>[], progress = <int>[];
      try {
        final work = link.receiveCompletedFile(
          seasonJob(1),
          move: mode != 'copy',
          onPhase: phases.add,
          onProgress: (done, total) => progress.add(done),
          cancelled: () => repo.cancel && repo.polls > 0,
        );
        if (mode == 'cancel') {
          await expectLater(work, throwsStateError);
          expect(repo.calls, isNot(contains('begin')));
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
          expect(progress.first, 12);
          expect(
            repo.calls.indexOf('media/transfer/status'),
            lessThan(repo.calls.indexOf('begin')),
          );
          if (mode != 'copy') expect(phases.last, '再次核對來源');
          if (mode == 'verify-failed') {
            expect(repo.calls, isNot(contains('media/transfer/commit')));
          }
        }
        expect(repo.calls, contains('media/release'));
      } finally {
        await link.close();
        link.dispose();
      }
    });
  }
}
