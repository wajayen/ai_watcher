import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_connection_health.dart';

void main() {
  test('one timeout preserves the established connection', () {
    var elapsed = Duration.zero;
    final health = LanConnectionHealth(elapsed: () => elapsed)..healthy();
    elapsed = const Duration(seconds: 6);
    expect(health.missed(), isFalse);
    health.healthy();
    expect(health.failures, 0);
  });
  test('repeated fast failures still observe the grace interval', () {
    var elapsed = Duration.zero;
    final health = LanConnectionHealth(elapsed: () => elapsed)..healthy();
    elapsed = const Duration(seconds: 5);
    expect(health.missed(), isFalse);
    elapsed = const Duration(seconds: 10);
    expect(health.missed(), isFalse);
    elapsed = const Duration(seconds: 15);
    expect(health.missed(), isFalse);
    elapsed = const Duration(seconds: 20);
    expect(health.missed(), isTrue);
  });
  test('authenticated traffic resets consecutive failure history', () {
    var elapsed = Duration.zero;
    final health = LanConnectionHealth(elapsed: () => elapsed)..healthy();
    elapsed = const Duration(seconds: 30);
    expect(health.missed(), isFalse);
    expect(health.missed(), isFalse);
    health.healthy();
    elapsed = const Duration(seconds: 35);
    expect(health.missed(), isFalse);
    expect(health.failures, 1);
    health.reset();
    expect(health.failures, 0);
  });
}
