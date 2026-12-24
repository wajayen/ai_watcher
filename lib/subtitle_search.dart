import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';

import 'subtitle_import.dart';

const subtitleSearchUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const subtitleSearchZipLimit = 8 * 1024 * 1024;

class SubtitleCandidate {
  const SubtitleCandidate({
    required this.title,
    required this.format,
    required this.languages,
    required this.downloadUrl,
  });

  final String title;
  final String format;
  final String languages;
  final String downloadUrl;
}

Future<List<SubtitleCandidate>> searchSubtitles(String query) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) return const [];
  final uri = Uri.parse(
    'https://assrt.net/sub/?searchword=${Uri.encodeComponent(trimmed)}',
  );
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(uri)
        .timeout(const Duration(seconds: 20));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    final response = await request.close();
    if (response.statusCode != 200) {
      throw FormatException('射手網搜尋回傳 HTTP ${response.statusCode}');
    }
    final html = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    return _parseSearch(html).take(12).toList();
  } finally {
    client.close();
  }
}

List<SubtitleCandidate> _parseSearch(String html) {
  final candidates = <SubtitleCandidate>[];
  for (final block in html.split('<div class="subitem"').skip(1)) {
    final download = RegExp(
      r"location\.href='(/download/[^']+\.zip)'",
    ).firstMatch(block);
    if (download == null) continue;
    final title =
        RegExp(
          r'class="introtitle"[^>]*title="([^"]*)"',
        ).firstMatch(block)?.group(1)?.trim() ??
        '';
    final format =
        RegExp(r'格式：\s*([^<]*)').firstMatch(block)?.group(1)?.trim() ?? '';
    final languages =
        RegExp(r'语言：\s*([^<]*)').firstMatch(block)?.group(1)?.trim() ?? '';
    if (title.isEmpty && format.isEmpty && languages.isEmpty) continue;
    candidates.add(
      SubtitleCandidate(
        title: title.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        format: format.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        languages: languages.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        downloadUrl: 'https://assrt.net${download.group(1)}',
      ),
    );
  }
  return candidates;
}

Future<String> downloadSubtitle(SubtitleCandidate candidate) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(Uri.parse(candidate.downloadUrl))
        .timeout(const Duration(seconds: 30));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    request.headers.set('Referer', 'https://assrt.net/sub/');
    final response = await request.close();
    if (response.statusCode != 200) {
      throw FormatException('射手網下載回傳 HTTP ${response.statusCode}');
    }
    final builder = BytesBuilder(copy: true);
    await for (final chunk in response) {
      if (builder.length > subtitleSearchZipLimit) {
        throw const FormatException('字幕壓縮檔超過 8 MB');
      }
      builder.add(chunk);
    }
    final archive = ZipDecoder().decodeBytes(builder.takeBytes());
    final entries = archive.files
        .where((file) => !file.isDirectory && file.size <= subtitleImportLimit)
        .toList();
    if (entries.isEmpty) {
      throw const FormatException('壓縮檔內沒有可解析的字幕檔');
    }
    entries.sort(
      (a, b) => _subtitlePriority(a.name) - _subtitlePriority(b.name),
    );
    final chosen = entries.first;
    return decodeSubtitle(Uint8List.fromList(chosen.content as List<int>));
  } finally {
    client.close();
  }
}

int _subtitlePriority(String name) {
  final lower = name.toLowerCase();
  var score = 0;
  if (lower.endsWith('.srt')) score -= 10;
  if (lower.endsWith('.ass')) score -= 5;
  if (lower.contains('chs&eng') || lower.contains('cht&eng')) score -= 4;
  if (lower.contains('chs') || lower.contains('cht')) score -= 2;
  if (lower.contains('eng')) score -= 1;
  return score;
}
