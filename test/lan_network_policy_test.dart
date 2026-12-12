import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_network_policy.dart';

void main() {
  test(
    'address order does not reconnect; changed IP and network callback do',
    () {
      var now = Duration.zero;
      final observer = LanNetworkObservation(elapsed: () => now);
      expect(observer.observe(['b', 'a']), LanNetworkChange.initial);
      now += const Duration(seconds: 5);
      expect(observer.observe(['a', 'b', 'b']), LanNetworkChange.unchanged);
      expect(observer.observe(['a', 'c']), LanNetworkChange.changed);
      expect(
        observer.observe(['a', 'c'], revision: 1),
        LanNetworkChange.changed,
      );
    },
  );
  test('sleep gap refreshes connectivity without inventing an IP change', () {
    var now = Duration.zero;
    final observer = LanNetworkObservation(elapsed: () => now);
    observer.observe(['synthetic']);
    now += const Duration(minutes: 5);
    expect(observer.observe(['synthetic']), LanNetworkChange.resumed);
    observer.reset();
    expect(observer.observe(['synthetic']), LanNetworkChange.initial);
  });
  test('healthy idle connection uses bounded scan windows', () {
    var now = Duration.zero;
    final schedule = LanDiscoverySchedule(elapsed: () => now)..started();
    now = const Duration(seconds: 19);
    expect(
      schedule.next(discovering: true, connected: true, unhealthy: false),
      LanDiscoveryAction.none,
    );
    now = const Duration(seconds: 20);
    expect(
      schedule.next(discovering: true, connected: true, unhealthy: false),
      LanDiscoveryAction.stop,
    );
    schedule.stopped();
    now = const Duration(seconds: 59);
    expect(
      schedule.next(discovering: false, connected: true, unhealthy: false),
      LanDiscoveryAction.none,
    );
    now = const Duration(seconds: 60);
    expect(
      schedule.next(discovering: false, connected: true, unhealthy: false),
      LanDiscoveryAction.start,
    );
  });
  test('a missing peer bypasses the scan idle interval', () {
    final schedule = LanDiscoverySchedule(elapsed: () => Duration.zero)
      ..stopped();
    expect(
      schedule.next(discovering: false, connected: true, unhealthy: true),
      LanDiscoveryAction.start,
    );
    expect(
      schedule.next(discovering: false, connected: false, unhealthy: false),
      LanDiscoveryAction.start,
    );
  });
}
