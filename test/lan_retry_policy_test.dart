import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_retry_policy.dart';
import 'package:watcher/diagnostic_coalescer.dart';

void main() {
  test(
    'offline retries back off and stay bounded, rediscovery does not erase failures',
    () {
      var now = Duration.zero;
      final policy = LanRetryPolicy(elapsed: () => now, random: () => 0);
      policy.observe('peer', ['old']);
      for (final seconds in [15, 30, 60, 120, 240, 300, 300]) {
        expect(policy.ready('peer'), isTrue);
        policy.endpointFailed('peer', 'old');
        policy.failed('peer', 'lan_network');
        policy.observe('peer', ['old']);
        expect(policy.remaining('peer'), Duration(seconds: seconds));
        expect(policy.ready('peer'), isFalse);
        now += Duration(seconds: seconds);
      }
    },
  );
  test(
    'new endpoint retries immediately and stale addresses are deprioritized',
    () {
      var now = Duration.zero;
      final policy = LanRetryPolicy(elapsed: () => now, random: () => 0);
      policy.observe('peer', ['old']);
      policy.endpointFailed('peer', 'old');
      policy.failed('peer', 'lan_network');
      policy.observe('peer', ['old', 'new']);
      expect(policy.ready('peer'), isTrue);
      expect(policy.candidates('peer', ['old', 'new'], automatic: true), [
        'new',
      ]);
      policy.succeeded('peer', 'new');
      now += const Duration(seconds: 30);
      expect(
        policy.candidates('peer', ['old', 'new'], automatic: true).first,
        'new',
      );
    },
  );
  test(
    'manual retry and network changes preserve authentication boundaries',
    () {
      final policy = LanRetryPolicy(
        elapsed: () => Duration.zero,
        random: () => 0,
      );
      policy.observe('peer', ['old']);
      policy.failed('peer', 'lan_identity');
      policy.observe('peer', ['old', 'new']);
      policy.networkChanged();
      expect(policy.ready('peer'), isFalse);
      policy.manual('peer');
      expect(policy.ready('peer'), isTrue);
      policy.endpointFailed('peer', 'old');
      policy.failed('peer', 'lan_network');
      expect(policy.ready('peer'), isFalse);
      policy.networkChanged();
      expect(policy.ready('peer'), isTrue);
    },
  );
  test(
    'automatic attempts are bounded while manual selection can test every address',
    () {
      final policy = LanRetryPolicy(random: () => 1);
      final addresses = [for (var i = 0; i < 16; i++) '$i'];
      policy.observe('peer', addresses);
      expect(
        policy.candidates('peer', addresses, automatic: true),
        hasLength(2),
      );
      expect(
        policy.candidates('peer', addresses, automatic: false),
        hasLength(16),
      );
    },
  );
  test(
    'diagnostic coalescer retains first error, counts repeats and forgets recovered incidents',
    () {
      var now = Duration.zero;
      final gate = DiagnosticCoalescer(elapsed: () => now, capacity: 2);
      expect(gate.admit('peer-a'), 0);
      expect(gate.admit('peer-a'), isNull);
      expect(gate.admit('peer-b'), 0);
      now = const Duration(minutes: 1);
      expect(gate.admit('peer-a'), 1);
      expect(gate.admit('peer-a'), isNull);
      expect(gate.forget('peer-a'), 1);
      expect(gate.admit('peer-a'), 0);
      expect(gate.admit('peer-c'), 0);
    },
  );
}
