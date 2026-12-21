import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/core_bridge.dart';
import 'package:watcher/models.dart';
import 'package:watcher/native_core_transport.dart';
import 'package:watcher/shared_source_reads.dart';
import 'package:watcher/catalog_browser.dart';

class _Transport extends NativeCoreTransport {
  final calls = <SourceResponse>[];
  final cancels = <SourceResponse>[];
  final pending = <Completer<SourceResponse>>[];
  @override
  Future<SourceResponse> request(SourceResponse input) async {
    if (input['action'] == 'cancelRead') {
      cancels.add(input);
      return {};
    }
    calls.add(input);
    final c = Completer<SourceResponse>();
    pending.add(c);
    return c.future;
  }
}

void main() {
  late _Transport transport;
  late NativeRepository repository;
  const drama = Drama(id: 'hongguo:1', source: 'hongguo', title: '測試');
  setUp(() {
    transport = _Transport();
    repository = NativeRepository(transport: transport);
  });
  for (final query in ['', '同一詞']) {
    test('independent browsers share catalog and search [$query]', () async {
      final a = CatalogBrowser(repository), b = CatalogBrowser(repository);
      final group = SourceGroup('hongguo', '紅果', [SourceSite.byId('hongguo')]);
      final first = a
          .load(group, query: query)
          .then<void>((_) {}, onError: (Object _) {});
      final second = b.load(group, query: query);
      await Future<void>.delayed(Duration.zero);
      expect(transport.calls, hasLength(1));
      await a.cancel();
      expect(transport.cancels, isEmpty);
      transport.pending.single.complete({
        'items': [drama.toJson()],
        'page': 1,
      });
      expect((await second).items.single.id, drama.id);
      await first;
      a.dispose();
      b.dispose();
    });
  }
  test(
    'identical detail shares and cancellation detaches only its reader',
    () async {
      final owner = Object();
      final first = repository.detailFor(owner, drama);
      final second = repository.detail(drama);
      expect(transport.calls, hasLength(1));
      final error = expectLater(first, throwsA(isA<AppFailure>()));
      await repository.cancelDetailFor(owner);
      await error;
      expect(transport.cancels, isEmpty);
      transport.pending.single.complete({
        'drama': drama.toJson(),
        'chapters': [],
      });
      expect((await second).drama.id, drama.id);
    },
  );
  test(
    'last cancellation stops native work and late completion cannot evict retry',
    () async {
      final original = repository.catalog('hongguo');
      final error = expectLater(original, throwsA(isA<AppFailure>()));
      await repository.cancelCatalog();
      await error;
      expect(
        transport.cancels.single['sequence'],
        transport.calls.first['sequence'],
      );
      expect(
        transport.cancels.single['session'],
        transport.calls.first['session'],
      );
      final next = repository.catalog('hongguo');
      transport.pending.first.complete({'page': 99});
      await Future<void>.delayed(Duration.zero);
      final again = repository.catalog('hongguo');
      expect(transport.calls, hasLength(2));
      expect(
        transport.calls.last['sequence'],
        greaterThan(transport.calls.first['sequence'] as int),
      );
      transport.pending.last.complete({'page': 1});
      expect((await next).page, 1);
      expect((await again).page, 1);
    },
  );
  test('failure is shared only until completion', () async {
    final a = repository.detail(drama), b = repository.detail(drama);
    final errors = [
      expectLater(a, throwsA(isA<AppFailure>())),
      expectLater(b, throwsA(isA<AppFailure>())),
    ];
    transport.pending.single.completeError(AppFailure('synthetic'));
    await Future.wait(errors);
    final retry = repository.detail(drama);
    expect(transport.calls, hasLength(2));
    transport.pending.last.complete({'drama': drama.toJson()});
    await retry;
  });
  test(
    'keys separate profile, epoch, source, page, category, force and query',
    () async {
      final reads = SharedSourceReads('owner', transport.request);
      final profile = Object();
      final requests = [
        for (final input in <SourceResponse>[
          {},
          {'source': 'other'},
          {'page': 2},
          {'category': 'new'},
          {'force': true},
          {'query': 'abc'},
        ])
          reads.request(input, Object(), profile, 1),
        reads.request({}, Object(), profile, 2),
        reads.request({}, Object(), Object(), 1),
      ];
      expect(transport.calls, hasLength(8));
      for (final c in transport.pending) {
        c.complete({});
      }
      await Future.wait(requests);
    },
  );
}
