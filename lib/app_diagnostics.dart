import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'app_layout.dart';
import 'diagnostic_redactor.dart';

abstract final class AppDiagnostics {
  static final _events = Queue<Map<String, Object?>>();
  static File? _shutdownLog;
  static Future<void> _shutdownWrites = Future<void>.value();

  static void enableShutdownLog(String directory) {
    _shutdownLog = File(
      '$directory${Platform.pathSeparator}logs${Platform.pathSeparator}shutdown.log',
    );
  }

  static void _persistShutdown(Map<String, Object?> event) {
    final file = _shutdownLog;
    if (file == null) return;
    final line = '${jsonEncode({'version': appVersion, ...event})}\n';
    _shutdownWrites = _shutdownWrites
        .then((_) async {
          await file.parent.create(recursive: true);
          if (await file.exists() && await file.length() >= 1024 * 1024) {
            final previous = File('${file.path}.previous');
            if (await previous.exists()) await previous.delete();
            await file.rename(previous.path);
          }
          await file.writeAsString(line, mode: FileMode.append, flush: true);
        })
        .catchError((Object error) {
          stderr.writeln('shutdown_log_failed: ${sanitize(error)}');
        });
  }

  static Future<void> flushShutdownLog() async {
    try {
      await _shutdownWrites.timeout(const Duration(seconds: 2));
    } catch (error) {
      stderr.writeln('shutdown_log_flush_failed: ${sanitize(error)}');
    }
  }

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
    Map<String, Object?>? metrics,
  }) {
    _events.add({
      'time': DateTime.now().toUtc().toIso8601String(),
      'event': event,
      if (source != null) 'source': sanitize(source),
      if (operation != null) 'operation': sanitize(operation),
      if (stage != null) 'stage': sanitize(stage),
      if (code != null) 'code': sanitize(code),
      'episode': ?episode,
      'durationMs': ?durationMs,
      if (message != null) 'message': sanitize(message),
      if (metrics != null) 'metrics': DiagnosticRedactor.value(metrics),
    });
    if (event.startsWith('shutdown_') || event == 'cleanup_failed') {
      _persistShutdown(_events.last);
    }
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
