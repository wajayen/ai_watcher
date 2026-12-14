import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/core_bridge.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/lan_retry_policy.dart';
import 'package:watcher/local_store.dart';
import 'lan_network_recovery_test.dart' show NetworkRepository;

class RetryRepository extends NetworkRepository {
  final attempted = <String>[];
  bool online = false;
  @override
  Future<Map<String, dynamic>> lan(
    String command, [
    Map<String, dynamic> data = const {},
  ]) async {
    if (command == 'allow') return {'token': 'f' * 64};
    if (command == 'request' && data['path'] == 'pair') {
      attempted.add(data['address'] as String);
      if (!online) throw AppFailure('synthetic offline', code: 'lan_network');
      return {
        'token': 'c' * 64,
        'account': 'd' * 32,
        'user': 'Synthetic',
        'sourceOptions': ['hongguo'],
        'autoSync': false,
      };
    }
    return super.lan(command, data);
  }
}

class RetryController extends LanController {
  RetryController(super.repository, super.store, LanRetryPolicy policy)
    : super(kind: 'computer', retryPolicy: policy);
  @override
  Future<void> rescan() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'controller avoids network calls during backoff and reconnects to new endpoint immediately',
    () async {
      SharedPreferences.setMockInitialValues({});
      final store = LocalStore.forTesting(
        await SharedPreferences.getInstance(),
      );
      await store.saveLanSettings({'enabled': true});
      final repo = RetryRepository();
      final policy = LanRetryPolicy(
        elapsed: () => Duration.zero,
        random: () => 0,
      );
      final link = RetryController(repo, store, policy);
      final peer = LanPeer(
        id: 'e' * 32,
        name: 'Synthetic',
        pin: 'f' * 64,
        kind: 'computer',
        port: 40001,
        addresses: ['192.168.1.2:40001'],
      );
      try {
        await link.ensureEnabled();
        await expectLater(
          link.connect(peer, automatic: true),
          throwsA(isA<AppFailure>()),
        );
        expect(repo.attempted, hasLength(1));
        await expectLater(
          link.connect(peer, automatic: true),
          throwsA(isA<AppFailure>()),
        );
        expect(repo.attempted, hasLength(1));
        repo.online = true;
        await link.connect(
          peer.withAddresses([...peer.addresses, '192.168.1.3:40002']),
          automatic: true,
        );
        expect(repo.attempted.last, '192.168.1.3:40002');
        expect(link.connection, isNotNull);
      } finally {
        await link.close();
        link.dispose();
        store.dispose();
      }
    },
  );
}
