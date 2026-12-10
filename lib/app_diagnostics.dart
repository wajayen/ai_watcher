import 'dart:collection';
import 'dart:io';

import 'app_layout.dart';
import 'diagnostic_redactor.dart';

abstract final class AppDiagnostics {
  static final _events = Queue<Map<String, Object?>>();
  static String sanitize(Object? value) => DiagnosticRedactor.message(value);

  static void record(
    String event, {
    String? source,
    String? operation,
    String? stage,
    String? code,
    int? episode,
    int? durationMs,
    Object? message,
  }) {
    _events.add({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': event,
      if (source != null) 'source': sanitize(source),
      if (operation != null) 'operation': sanitize(operation),
      if (stage != null) 'stage': sanitize(stage),
      if (code != null) 'code': sanitize(code),
      if (episode != null) 'episode': episode,
      if (durationMs != null) 'durationMs': durationMs,
      if (message != null) 'message': sanitize(message),
    });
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
  };
}
