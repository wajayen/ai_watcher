import 'dart:collection';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'app_layout.dart';
import 'diagnostic_redactor.dart';
import 'diagnostic_journal.dart';

abstract final class AppDiagnostics {
  static final _events = Queue<Map<String, Object?>>();
  static DiagnosticJournal? _journal;
  static List<Map<String, Object?>> _previousEvents = [];

  static void enableShutdownLog(String directory) {
    final previous = _journal;
    if (previous != null) unawaited(previous.flush());
    final journal = DiagnosticJournal(
      File(
        '$directory${Platform.pathSeparator}logs${Platform.pathSeparator}events.log',
      ),
    );
    _journal = journal;
    unawaited(
      journal.readRecent().then((events) {
        if (identical(_journal, journal)) _previousEvents = events;
      }),
    );
  }

  static Future<void> flushShutdownLog() async {
    try {
      await _journal?.flush().timeout(const Duration(seconds: 2));
    } catch (_) {
      stderr.writeln('diagnostic_log_flush_pending');
    }
  }

  static String sanitize(Object? value) => DiagnosticRedactor.message(value);

  static Object? _boundedMetrics(Map<String, Object?> metrics) {
    final safe = DiagnosticRedactor.value(metrics);
    return jsonEncode(safe).length > 8192 ? {'truncated': true} : safe;
  }

  static void record(
    String event, {
    String? source,
    String? operation,
    String? stage,
    String? code,
    int? episode,
    int? durationMs,
    Object? message,
    Map<String, Object?>? metrics,
  }) {
    _events.add({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': sanitize(event),
      if (source != null) 'source': sanitize(source),
      if (operation != null) 'operation': sanitize(operation),
      if (stage != null) 'stage': sanitize(stage),
      if (code != null) 'code': sanitize(code),
      'episode': ?episode,
      'durationMs': ?durationMs,
      if (message != null) 'message': sanitize(message),
      if (metrics != null) 'metrics': _boundedMetrics(metrics),
    });
    _journal?.add({'version': appVersion, ..._events.last});
    while (_events.length > 300) {
      _events.removeFirst();
    }
  }

  static Map<String, Object?> report(Map<String, dynamic> native) => {
    'schema': 1,
    'app': appName,
    'version': appVersion,
    'allSources': allSourcesEnabled,
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'platform': Platform.operatingSystem,
    'platformVersion': sanitize(Platform.operatingSystemVersion),
    'dartVersion': Platform.version.split(' ').first,
    'native': DiagnosticRedactor.value(native),
    'events': _events.toList(),
    'previousEvents': _previousEvents,
    'journal': {
      'dropped': _journal?.dropped ?? 0,
      'queued': _journal?.queuedEntries ?? 0,
      'writeFailed': _journal?.writeFailed ?? false,
    },
  };
}
