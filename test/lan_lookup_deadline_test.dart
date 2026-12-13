import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/lan_lookup_deadline.dart';

void main() {
  test(
    'all lookup stages share one deadline and release late resources',
    () async {
      final lookup = LanLookupDeadline(
        const Duration(milliseconds: 60),
        () => true,
      );
      final pending = Completer<String>();
      final discarded = <String>[];
      await lookup.wait(Future<void>.delayed(const Duration(milliseconds: 35)));
      final watch = Stopwatch()..start();
      await expectLater(
        lookup.wait(
          pending.future,
          discard: (token) async {
            discarded.add(token);
          },
        ),
        throwsA(isA<LanLookupStopped>()),
      );
      expect(watch.elapsedMilliseconds, lessThan(150));
      expect(lookup.expired, isTrue);
      pending.complete('late-token');
      await Future<void>.delayed(Duration.zero);
      expect(discarded, ['late-token']);
    },
  );
  test(
    'explicit cancellation returns immediately without adopting late gateway',
    () async {
      final lookup = LanLookupDeadline(const Duration(seconds: 10), () => true);
      final pending = Completer<int>();
      var released = false;
      final work = lookup.wait(
        pending.future,
        discard: (_) async {
          released = true;
        },
      );
      lookup.cancel();
      await expectLater(work, throwsA(isA<LanLookupStopped>()));
      expect(lookup.expired, isFalse);
      pending.complete(1);
      await Future<void>.delayed(Duration.zero);
      expect(released, isTrue);
    },
  );
  test('profile invalidation discards an arriving resource', () async {
    var current = true;
    final lookup = LanLookupDeadline(const Duration(seconds: 1), () => current);
    var released = false;
    current = false;
    await expectLater(
      lookup.wait(
        Future.value('token'),
        discard: (_) async {
          released = true;
        },
      ),
      throwsA(isA<LanLookupStopped>()),
    );
    expect(released, isTrue);
    lookup.cancel();
  });
}
