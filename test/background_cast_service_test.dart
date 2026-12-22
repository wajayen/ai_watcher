import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_async_platform_interface.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:watcher/background_downloads.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const methods = MethodChannel('flutter_foreground_task/methods');
  final calls = <MethodCall>[];
  final asyncStore = InMemorySharedPreferencesAsync.empty();
  var serviceRunning = false;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    calls.clear();
    serviceRunning = false;
    SharedPreferences.setMockInitialValues({});
    SharedPreferencesAsyncPlatform.instance = asyncStore;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(methods, (call) async {
          calls.add(call);
          switch (call.method) {
            case 'isRunningService':
              return serviceRunning;
            case 'requestNotificationPermission':
              return 0;
            case 'startService':
              serviceRunning = true;
              return null;
            default:
              return null;
          }
        });
  });

  test('empty cast receipt counts as inactive for idle reclaim', () {
    expect(BackgroundDownloads.castDeliveryActive(null), isFalse);
    expect(BackgroundDownloads.castDeliveryActive(''), isFalse);
    expect(BackgroundDownloads.castDeliveryActive('Living Room TV'), isTrue);
  });

  test('activating cast starts the media playback service', () async {
    await BackgroundDownloads.setCastActive(true, deviceName: 'Living Room TV');
    final start = calls.where((call) => call.method == 'startService').toList();
    expect(start, hasLength(1));
    final options = start.single.arguments as Map<Object?, Object?>;
    expect(options['serviceTypes'], [
      ForegroundServiceTypes.mediaPlayback.rawValue,
    ]);
    expect(options['notificationContentText'], contains('Living Room TV'));
    expect(
      await SharedPreferencesAsync().getString('watcher.cast.delivery'),
      'Living Room TV',
    );
  });

  test(
    'hiding cast receipt clears delivery and refreshes notification',
    () async {
      await SharedPreferencesAsync().setString(
        'watcher.cast.delivery',
        'Living Room TV',
      );
      serviceRunning = true;
      await BackgroundDownloads.hideCastNotification();
      expect(
        await SharedPreferencesAsync().getString('watcher.cast.delivery'),
        '',
      );
      final updates = calls
          .where((call) => call.method == 'updateService')
          .toList();
      expect(updates, isNotEmpty);
      final options = updates.last.arguments as Map<Object?, Object?>;
      expect(options['notificationContentText'], '正在處理背景工作');
    },
  );

  test('concurrent cast changes run in queue order', () async {
    final activate = BackgroundDownloads.setCastActive(true, deviceName: 'TV');
    final hide = BackgroundDownloads.hideCastNotification();
    await Future.wait([activate, hide]);
    final order = calls.map((call) => call.method).toList();
    expect(
      order.indexOf('startService'),
      lessThan(order.indexOf('updateService')),
    );
    expect(
      await SharedPreferencesAsync().getString('watcher.cast.delivery'),
      '',
    );
  });
}
