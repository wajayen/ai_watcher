import 'dart:convert';
import 'dart:io';

const asrAudioLimit = 24 * 1024 * 1024;

class AsrSubtitle {
  const AsrSubtitle({required this.text, required this.model});
  final String text;
  final String model;
}

/// 把本機音軌檔案送到 OpenAI 相容的音軌轉錄介面，回傳可直接載入播放器的 SRT 文字。
Future<AsrSubtitle> generateAsrSubtitle(
  String path, {
  required String apiUrl,
  required String apiKey,
  required String model,
}) async {
  final file = File(path);
  if (!file.existsSync()) throw FormatException('找不到本機音軌檔案');
  final size = file.lengthSync();
  if (size == 0) throw const FormatException('本機音軌檔案是空的');
  if (size > asrAudioLimit) {
    throw const FormatException('音軌檔案超過 24 MB，AI 辨識上限');
  }
  final endpoint = apiUrl.trim();
  if (endpoint.isEmpty) throw const FormatException('尚未設定 AI 音軌辨識服務位址');
  final key = apiKey.trim();
  if (key.isEmpty) throw const FormatException('尚未設定 AI 音軌辨識 API 金鑰');

  final bytes = await file.readAsBytes();
  final boundary = 'watcherasr${DateTime.now().microsecondsSinceEpoch}';
  final request = await HttpClient()
      .postUrl(Uri.parse(endpoint))
      .timeout(const Duration(seconds: 120));
  request.headers.set('Authorization', 'Bearer $key');
  request.headers.set(
      HttpHeaders.contentTypeHeader,
      'multipart/form-data; boundary=$boundary',
    );
  request.write('--$boundary\r\n');
  request.write('Content-Disposition: form-data; name="file"; filename="${_fileName(path)}"\r\n');
  request.write('Content-Type: application/octet-stream\r\n\r\n');
  request.add(bytes);
  request.write('--$boundary\r\n');
  request.write('Content-Disposition: form-data; name="model"\r\n\r\n${model.trim()}\r\n');
  request.write('--$boundary\r\n');
  request.write('Content-Disposition: form-data; name="response_format"\r\n\r\nverbose_json\r\n');
  request.write('--$boundary--\r\n');
  final response = await request.close();
  final body = await response
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  if (response.statusCode != 200) {
    throw FormatException('AI 音軌辨識回傳 HTTP ${response.statusCode}');
  }
  final decoded = jsonDecode(body);
  if (decoded is! Map<String, dynamic>) throw const FormatException('AI 音軌辨識回傳格式無法解析');
  final error = decoded['error'];
  if (error is Map && error['message'] is String) {
    throw FormatException('AI 音軌辨識失敗：${error['message']}');
  }
  final segments = decoded['segments'];
  if (segments is List && segments.isNotEmpty) {
    final text = segmentsToSrt(segments);
    if (text.isEmpty) throw const FormatException('AI 音軌辨識沒有產生任何字幕');
    return AsrSubtitle(text: text, model: model.trim());
  }
  final raw = decoded['text'];
  if (raw is String && raw.trim().isNotEmpty) {
    final text = '1\n00:00:00,000 --> 00:20:00,000\n${raw.trim()}\n';
    return AsrSubtitle(text: text, model: model.trim());
  }
  throw const FormatException('AI 音軌辨識回傳沒有字幕內容');
}

String _fileName(String path) => path.split(Platform.pathSeparator).last;

String segmentsToSrt(List<dynamic> segments) {
  final buffer = StringBuffer();
  var index = 1;
  for (final entry in segments) {
    if (entry is! Map<String, dynamic>) continue;
    final text = entry['text'];
    if (text is! String || text.trim().isEmpty) continue;
    final start = formatSrtTime(Duration(microseconds: _msToMicros(entry['start'])));
    final end = formatSrtTime(Duration(microseconds: _msToMicros(entry['end'])));
    buffer.writeln(index++);
    buffer.writeln('$start --> $end');
    buffer.writeln(text.trim());
    buffer.writeln();
  }
  return buffer.toString();
}

int _msToMicros(dynamic value) {
  if (value is num) return (value.toDouble() * 1000000).round();
  return 0;
}

String formatSrtTime(Duration duration) {
  final micros = duration.inMicroseconds.abs();
  final hours = micros ~/ 3600000000;
  final minutes = (micros ~/ 60000000) % 60;
  final seconds = (micros ~/ 1000000) % 60;
  final millis = micros % 1000000 ~/ 1000;
  final parts = [hours, minutes, seconds];
  return '${parts.map((part) => part.toString().padLeft(2, '0')).join(':')},${millis.toString().padLeft(3, '0')}';
}
