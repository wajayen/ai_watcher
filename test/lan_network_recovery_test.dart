import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'fixtures.dart';

class NetworkRepository extends FixtureRepository {
  String generation = '';
  int starts = 0, refreshes = 0;
  Map<String, dynamic> info() => {
    'alive': true,
    'generation': generation,
    'deviceId': 'b' * 32,
    'pin': 'c' * 64,
    'name': 'Synthetic',
    'kind': 'computer',
    'port': 41000 + starts,
    'protocol': 1,
    'addresses': ['192.168.1.100:${41000 + starts}'],
    'mediaActive': false,
  };
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'start') {
      generation = (++starts).toRadixString(16).padLeft(32, '0');
      return info();
    }
    if (command == 'stop') {
      if (data['generation'] == generation) generation = '';
      return {};
    }
    if (command == 'poll') {
      await Future<void>.delayed(const Duration(milliseconds: 20));
      return {};
    }
    if (command == 'networkState' || command == 'networkChanged') {
      if (generation.isEmpty || data['generation'] != generation) {
        return {'alive': false};
      }
      if (command == 'networkChanged') refreshes++;
      return info();
    }
    return {};
  }
}

class NetworkController extends LanController {
  NetworkController(super.repository, super.store) : super(kind: 'computer');
  int scans = 0;
  @override
  Future<void> rescan() async {
    scans++;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final lost in [true, false]) {
    test(
      'local receiver ${lost ? 'restart' : 'network refresh'} preserves pairing identity',
      () async {
        SharedPreferences.setMockInitialValues({});
        final store = LocalStore.forTesting(
          await SharedPreferences.getInstance(),
        );
        await store.saveLanSettings({'enabled': true});
        final repository = NetworkRepository();
        final controller = NetworkController(repository, store);
        try {
          await controller.ensureEnabled();
          final before = controller.local!;
          if (lost) repository.generation = '';
          await controller.refreshConnection();
          expect(controller.receiving, isTrue);
          expect(controller.local!.id, before.id);
          expect(controller.local!.pin, before.pin);
          expect(repository.starts, lost ? 2 : 1);
          if (!lost) expect(repository.refreshes, 1);
          expect(controller.scans, greaterThanOrEqualTo(2));
        } finally {
          await controller.close();
          controller.dispose();
        }
      },
    );
  }
}
