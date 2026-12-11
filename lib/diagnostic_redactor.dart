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

  static Object? value(Object? input, [int depth = 0]) {
    if (depth > 12) return '[redacted depth]';
    if (input is Map) {
      return <String, Object?>{
        for (final entry in input.entries)
          entry.key.toString(): sensitive(entry.key.toString())
              ? '[redacted]'
              : value(entry.value, depth + 1),
      };
    }
    if (input is Iterable) {
      return input.map((item) => value(item, depth + 1)).toList();
    }
    if (input is String) return text(input);
    if (input == null || input is num || input is bool) return input;
    return text(input.toString());
  }

  static String text(String input) {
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
