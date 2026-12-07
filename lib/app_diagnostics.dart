import 'dart:collection';
import 'dart:io';

import 'app_layout.dart';

abstract final class AppDiagnostics {
  static final _events = Queue<Map<String, Object?>>();
  static final _urls = RegExp(
    r'''(?:https?|socks5h?)://[^\s"'<>]+''',
    caseSensitive: false,
  );
  static final _credentials = RegExp(
    r'(authorization|cookie|token|password|secret|api[_-]?key)\s*[:=]\s*[^\s,;]+',
    caseSensitive: false,
  );

  static String sanitize(Object? value) {
    var text = value?.toString() ?? '';
    text = text.replaceAllMapped(_urls, (match) {
      final uri = Uri.tryParse(match.group(0)!);
      return uri == null
          ? '[redacted URL]'
          : '${uri.scheme}://${uri.host}/[redacted]';
    });
    text = text.replaceAllMapped(
      _credentials,
      (match) => '${match.group(1)}=[redacted]',
    );
    return text.length > 1200 ? text.substring(0, 1200) : text;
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
    'native': native,
    'events': _events.toList(),
  };
}
