import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'fixtures.dart';

class ReleaseRepository extends FixtureRepository {
  int closes = 0;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'mediaClose' && ++closes == 1) {
      throw StateError('synthetic gateway close failure');
    }
    return {};
  }
}

class ReceivingController extends LanController {
  ReceivingController(super.repository, super.store) : super(kind: 'computer');
  @override
  bool get receiving => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('failed local gateway close retains a retryable session', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    final repository = ReleaseRepository();
    final controller = ReceivingController(repository, store);
    try {
      await expectLater(
        controller.releaseDownloadedPlayback('lan-media:synthetic'),
        throwsStateError,
      );
      await controller.releaseDownloadedPlayback('lan-media:synthetic');
      expect(repository.closes, 2);
    } finally {
      await controller.close();
      controller.dispose();
    }
  });
}
