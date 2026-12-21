import 'dart:async';
import 'dart:convert';
import 'app_failure.dart';
import 'native_protocol.dart';

typedef SourceResponse = Map<String, dynamic>;
typedef ReadTicket = ({String session, int sequence});
typedef _Key = ({Object? profile, int? epoch, String payload});

class _Flight {
  _Flight(this.ticket, this.source, this.category);
  final ReadTicket ticket;
  final String? source, category;
  final listeners = Map<Object, Completer<SourceResponse>>.identity();
}

class SharedSourceReads {
  SharedSourceReads(this.owner, this.send);
  final String owner;
  final Future<SourceResponse> Function(SourceResponse) send;
  final _active = <_Key, _Flight>{};
  int _sequence = 0;

  Future<SourceResponse> request(
    SourceResponse input,
    Object listener,
    Object? profile,
    int? epoch,
  ) {
    final key = (profile: profile, epoch: epoch, payload: jsonEncode(input));
    final existing = _active[key];
    if (existing != null) {
      return existing.listeners
          .putIfAbsent(listener, Completer<SourceResponse>.new)
          .future;
    }
    final sessions = {for (final f in _active.values) f.ticket.session};
    var slot = 0;
    while (sessions.contains('$owner:shared-$slot')) {
      slot++;
    }
    final ticket = (session: '$owner:shared-$slot', sequence: ++_sequence);
    final flight = _Flight(
      ticket,
      input['source'] as String?,
      input['category'] as String?,
    );
    _active[key] = flight;
    final result = flight.listeners[listener] = Completer<SourceResponse>();
    unawaited(_run(key, flight, input));
    return result.future;
  }

  Future<void> _run(_Key key, _Flight flight, SourceResponse input) async {
    try {
      final data = await send({
        ...input,
        'session': flight.ticket.session,
        'sequence': flight.ticket.sequence,
      });
      for (final listener in flight.listeners.values) {
        listener.complete(data);
      }
    } catch (e, stack) {
      for (final listener in flight.listeners.values) {
        listener.completeError(e, stack);
      }
    } finally {
      if (identical(_active[key], flight)) {
        _active.remove(key);
      }
    }
  }

  ReadTicket? preview(Object listener, String source, String category) {
    for (final f in _active.values) {
      if (f.source == source &&
          f.category == category &&
          f.listeners.containsKey(listener)) {
        return f.ticket;
      }
    }
    return null;
  }

  Future<void> cancel(Object listener) async {
    final stopped = <ReadTicket>[];
    _active.removeWhere((key, f) {
      final c = f.listeners.remove(listener);
      if (c == null) return false;
      c.completeError(AppFailure('已取消載入', code: 'cancelled'));
      if (f.listeners.isNotEmpty) return false;
      stopped.add(f.ticket);
      return true;
    });
    await Future.wait(
      stopped.map((ticket) async {
        try {
          await send({
            'action': NativeAction.cancelRead,
            'session': ticket.session,
            'sequence': ticket.sequence,
          });
        } catch (_) {}
      }),
    );
  }
}
