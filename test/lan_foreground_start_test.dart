import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:watcher/lan_controller.dart';
import 'package:watcher/local_store.dart';
import 'fixtures.dart';

class ForegroundRepository extends FixtureRepository {
  String generation = '';
  int starts = 0;
  Map<String, dynamic> info() => {
    'alive': true,
    'generation': generation,
    'deviceId': 'b' * 32,
    'pin': 'c' * 64,
    'name': 'Synthetic',
    'kind': 'computer',
    'port': 41000,
    'protocol': 1,
    'addresses': ['192.168.1.100:41000'],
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
    if (command == 'poll') return {};
    if (command == 'networkState' || command == 'networkChanged') {
      if (generation.isEmpty || data['generation'] != generation) {
        return {'alive': false};
      }
      return info();
    }
    return {};
  }
}

class DeferredForegroundController extends LanController {
  DeferredForegroundController(super.repository, super.store)
    : super(kind: 'computer');
  @override
  bool get deferForegroundServiceStart => true;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('Android 區網前景服務延遲到恢復前景才啟動', () async {
    SharedPreferences.setMockInitialValues({});
    final store = LocalStore.forTesting(await SharedPreferences.getInstance());
    await store.saveLanSettings({'enabled': true});
    final repository = ForegroundRepository();
    final calls = <String>[];
    const channel = MethodChannel('duanju/device');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (MethodCall call) async {
          if (call.method == 'lanBackground') {
            calls.add(call.arguments['enabled'].toString());
          }
          if (call.method == 'lanStatus') return {'active': true};
          return null;
        });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final controller = DeferredForegroundController(repository, store);
    try {
      await TestWidgetsFlutterBinding.instance.runAsync(() async {
        await controller.ensureEnabled();
      });
      expect(calls, isEmpty, reason: '背景狀態不應該啟動前景服務');
      TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
        AppLifecycleState.resumed,
      );
      await TestWidgetsFlutterBinding.instance.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      expect(calls, contains('true'), reason: '恢復前景後必須補啟動');
    } finally {
      await controller.close();
      debugDefaultTargetPlatformOverride = null;
      controller.dispose();
    }
  });
}
