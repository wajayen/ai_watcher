import 'dart:convert';

abstract final class DiagnosticRedactor {
  static final _sensitive = RegExp(
    r'(^|[_-])(authorization|cookie|set_cookie|token|password|secret|api_key|access_token|refresh_token)$',
    caseSensitive: false,
  );
  static final _quoted = RegExp(
    r'''(["'](?:authorization|cookie|set-cookie|token|password|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)["']\s*[:=]\s*)(?:"(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')''',
    caseSensitive: false,
  );
  static final _headers = RegExp(
    r'\b(authorization|proxy-authorization|cookie|set-cookie)\s*[:=][^\r\n]*',
    caseSensitive: false,
  );
  static final _fields = RegExp(
    r'\b(token|password|secret|api[_-]?key|access[_-]?token|refresh[_-]?token)\s*[:=]\s*[^\s,;&}\]]+',
    caseSensitive: false,
  );
  static final _auth = RegExp(
    r'\b(Bearer|Basic)\s+[^\s,"\x27;]+',
    caseSensitive: false,
  );
  static final _urls = RegExp(
    r'''(?:https?|socks5h?)://[^\s"'<>]+''',
    caseSensitive: false,
  );

  static bool sensitive(String key) {
    final normalized = key.replaceAllMapped(
      RegExp(r'([a-z])([A-Z])'),
      (match) => '${match[1]}_${match[2]}',
    );
    return _sensitive.hasMatch(normalized.replaceAll('-', '_'));
  }

  static Object? value(Object? input, [int depth = 0]) =>
      _value(input, depth, [0]);

  static Object? _value(Object? input, int depth, List<int> visited) {
    if (++visited[0] > 1024 || depth > 12) return '[truncated diagnostic]';
    if (input is Map) {
      final result = <String, Object?>{};
      for (final entry in input.entries.take(64)) {
        final key = entry.key.toString();
        if (key.length > 120) {
          result['truncated_key_${result.length}'] = '[truncated]';
          continue;
        }
        result[key] = sensitive(key)
            ? '[redacted]'
            : _value(entry.value, depth + 1, visited);
      }
      return result;
    }
    if (input is Iterable) {
      return input
          .take(64)
          .map((item) => _value(item, depth + 1, visited))
          .toList();
    }
    if (input is String) {
      final safe = text(input);
      return safe.length > 1200 ? safe.substring(0, 1200) : safe;
    }
    if (input == null || input is num || input is bool) return input;
    return text(input.toString());
  }

  static String text(String input) {
    if (input.length > 16384) return '[truncated oversized diagnostic text]';
    try {
      final document = jsonDecode(input);
      if (document is Map || document is List) {
        return jsonEncode(value(document));
      }
    } on FormatException {
      if (input.contains('\n')) {
        return input.split('\n').map(text).join('\n');
      }
    }
    var output = input.replaceAllMapped(
      _quoted,
      (match) => '${match[1]}"[redacted]"',
    );
    output = output.replaceAllMapped(
      _headers,
      (match) => '${match[1]}=[redacted]',
    );
    output = output.replaceAllMapped(
      _fields,
      (match) => '${match[1]}=[redacted]',
    );
    output = output.replaceAllMapped(
      _auth,
      (match) => '${match[1]} [redacted]',
    );
    return output.replaceAllMapped(_urls, (match) {
      final uri = Uri.tryParse(match[0]!);
      return uri == null
          ? '[redacted URL]'
          : '${uri.scheme}://${uri.host}/[redacted]';
    });
  }

  static String message(Object? input) {
    if (input is String && input.length > 16384) {
      return '[truncated oversized diagnostic text]';
    }
    Object? structured = input;
    if (input is String) {
      try {
        structured = jsonDecode(input);
      } on FormatException {
        structured = input;
      }
    }
    final safe = value(structured);
    final result = safe is String ? safe : jsonEncode(safe);
    return result.length > 1200 ? result.substring(0, 1200) : result;
  }
}
