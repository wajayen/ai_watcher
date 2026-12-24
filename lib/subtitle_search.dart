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
    required this.site,
    required this.title,
    required this.format,
    required this.languages,
    required this.downloadUrl,
    this.subhdSid,
  });

  final String site;
  final String title;
  final String format;
  final String languages;
  final String downloadUrl;
  final String? subhdSid;
}

class SubtitleSearchOutcome {
  const SubtitleSearchOutcome({required this.candidates, required this.notes});

  final List<SubtitleCandidate> candidates;
  final List<String> notes;
}

Future<SubtitleSearchOutcome> searchSubtitles(String query) async {
  final trimmed = query.trim();
  if (trimmed.isEmpty) {
    return const SubtitleSearchOutcome(candidates: [], notes: []);
  }
  final candidates = <SubtitleCandidate>[];
  final notes = <String>[];
  await _searchAssrt(trimmed, candidates, notes);
  if (candidates.isEmpty) {
    await _searchSubhd(trimmed, candidates, notes);
  }
  return SubtitleSearchOutcome(candidates: candidates, notes: notes);
}

Future<void> _searchAssrt(
  String query,
  List<SubtitleCandidate> candidates,
  List<String> notes,
) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(
          Uri.parse(
            'https://assrt.net/sub/?searchword=${Uri.encodeComponent(query)}',
          ),
        )
        .timeout(const Duration(seconds: 20));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    final response = await request.close();
    if (response.statusCode != 200) {
      notes.add('射手網搜尋回傳 HTTP ${response.statusCode}');
      return;
    }
    final html = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    candidates.addAll(_parseAssrt(html).take(12));
    if (candidates.isEmpty) notes.add('射手網找不到相符的字幕');
  } catch (error) {
    notes.add('射手網搜尋失敗：$error');
  } finally {
    client.close();
  }
}

List<SubtitleCandidate> _parseAssrt(String html) {
  final candidates = <SubtitleCandidate>[];
  for (final block in html.split('<div class="subitem"').skip(1)) {
    if (block.contains('style="display:none;"')) continue;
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
        site: '射手網',
        title: title.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        format: format.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        languages: languages.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        downloadUrl: 'https://assrt.net${download.group(1)}',
      ),
    );
  }
  return candidates;
}

Future<void> _searchSubhd(
  String query,
  List<SubtitleCandidate> candidates,
  List<String> notes,
) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(
          Uri.parse('https://subhd.tv/search/${Uri.encodeComponent(query)}'),
        )
        .timeout(const Duration(seconds: 20));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    final response = await request.close();
    if (response.statusCode != 200) {
      notes.add('SubHD 搜尋回傳 HTTP ${response.statusCode}');
      return;
    }
    final html = await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
    final blocks = _parseSubhd(html).take(8).toList();
    if (blocks.isEmpty) {
      notes.add('SubHD 找不到相符的字幕');
      return;
    }
    for (final block in blocks) {
      try {
        candidates.add(await _subhdCandidate(client, block));
      } catch (error) {
        notes.add('SubHD ${block.title} 下載前處理失敗：$error');
      }
      if (candidates.isNotEmpty) break;
    }
  } catch (error) {
    notes.add('SubHD 搜尋失敗：$error');
  } finally {
    client.close();
  }
}

class _SubhdBlock {
  const _SubhdBlock({
    required this.title,
    required this.fileName,
    required this.format,
    required this.languages,
    required this.detailUrl,
  });

  final String title;
  final String fileName;
  final String format;
  final String languages;
  final String detailUrl;
}

List<_SubhdBlock> _parseSubhd(String html) {
  final blocks = <_SubhdBlock>[];
  for (final section
      in html
          .split('<div class="bg-white shadow-sm rounded-3 mb-4">')
          .skip(1)) {
    final detail = RegExp(r"href='/a/([^']+)'").firstMatch(section);
    if (detail == null) continue;
    final title =
        RegExp(
          r'class="link-dark align-middle"[^>]*>\s*([^<]*)',
        ).firstMatch(section)?.group(1)?.trim() ??
        '';
    final fileName =
        RegExp(
          r'class="view-text text-secondary">\s*<a[^>]*>\s*([^<]*)',
        ).firstMatch(section)?.group(1)?.trim() ??
        '';
    final languages =
        RegExp(
          r'class="p-1 fw-bold">\s*([^<]*)',
        ).firstMatch(section)?.group(1)?.trim() ??
        '';
    final format =
        RegExp(
          r'class="p-1 text-secondary">\s*([^<]*)',
        ).firstMatch(section)?.group(1)?.trim() ??
        '';
    if (title.isEmpty && fileName.isEmpty) continue;
    blocks.add(
      _SubhdBlock(
        title: title.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        fileName: fileName.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        format: format.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        languages: languages.replaceAll(RegExp(r'[\x00-\x1f]'), ' '),
        detailUrl: 'https://subhd.tv/a/${detail.group(1)}',
      ),
    );
  }
  return blocks;
}

Future<SubtitleCandidate> _subhdCandidate(
  HttpClient client,
  _SubhdBlock block,
) async {
  final detailRequest = await client
      .getUrl(Uri.parse(block.detailUrl))
      .timeout(const Duration(seconds: 20));
  detailRequest.headers.set('User-Agent', subtitleSearchUserAgent);
  final detailResponse = await detailRequest.close();
  if (detailResponse.statusCode != 200) {
    throw FormatException('詳情頁 HTTP ${detailResponse.statusCode}');
  }
  final detailHtml = await detailResponse
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final sid = RegExp(r'data-sid="([^"]+)"').firstMatch(detailHtml)?.group(1);
  if (sid == null || sid.isEmpty) throw const FormatException('找不到下載 ID');
  final prepare = await client
      .openUrl('POST', Uri.parse('https://subhd.tv/api/sub/prepare-download'))
      .timeout(const Duration(seconds: 20));
  prepare.headers.set('User-Agent', subtitleSearchUserAgent);
  prepare.headers.set('Content-Type', 'application/json; charset=utf-8');
  prepare.headers.set('Referer', block.detailUrl);
  prepare.write('{"sid":"$sid"}');
  final prepareResponse = await prepare.close();
  final body = await prepareResponse
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  if (prepareResponse.statusCode != 200) {
    throw FormatException('下載準備 HTTP ${prepareResponse.statusCode}');
  }
  final url = RegExp(r'"url"\s*:\s*"(/down/[^"]+)"').firstMatch(body)?.group(1);
  if (url == null) throw const FormatException('下載準備未回傳連結');
  final fileRequest = await client
      .getUrl(Uri.parse('https://subhd.tv$url'))
      .timeout(const Duration(seconds: 30));
  fileRequest.headers.set('User-Agent', subtitleSearchUserAgent);
  fileRequest.headers.set('Referer', block.detailUrl);
  fileRequest.headers.set('Accept', '*/*');
  fileRequest.headers.set('Sec-Fetch-Dest', 'document');
  fileRequest.headers.set('Sec-Fetch-Mode', 'navigate');
  final fileResponse = await fileRequest.close();
  if (fileResponse.statusCode == 403) {
    throw const FormatException('SubHD 下載被 Cloudflare 攔截（HTTP 403）');
  }
  if (fileResponse.statusCode != 200) {
    throw FormatException('下載回傳 HTTP ${fileResponse.statusCode}');
  }
  return SubtitleCandidate(
    site: 'SubHD',
    title: (block.title.isEmpty ? block.fileName : block.title),
    format: block.format,
    languages: block.languages,
    downloadUrl: 'https://subhd.tv$url',
    subhdSid: sid,
  );
}

Future<String> downloadSubtitle(SubtitleCandidate candidate) async {
  final client = HttpClient();
  try {
    final request = await client
        .getUrl(Uri.parse(candidate.downloadUrl))
        .timeout(const Duration(seconds: 30));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    request.headers.set(
      'Referer',
      candidate.site == 'SubHD'
          ? 'https://subhd.tv/'
          : 'https://assrt.net/sub/',
    );
    final response = await request.close();
    if (response.statusCode != 200) {
      throw FormatException(
        '${candidate.site} 下載回傳 HTTP ${response.statusCode}',
      );
    }
    final builder = BytesBuilder(copy: true);
    await for (final chunk in response) {
      if (builder.length > subtitleSearchZipLimit) {
        throw const FormatException('字幕壓縮檔超過 8 MB');
      }
      builder.add(chunk);
    }
    final bytes = builder.takeBytes();
    if (_isZip(bytes)) {
      final archive = ZipDecoder().decodeBytes(bytes);
      final entries = archive.files
          .where(
            (file) => !file.isDirectory && file.size <= subtitleImportLimit,
          )
          .toList();
      if (entries.isEmpty) {
        throw const FormatException('壓縮檔內沒有可解析的字幕檔');
      }
      entries.sort(
        (a, b) => _subtitlePriority(a.name) - _subtitlePriority(b.name),
      );
      return decodeSubtitle(
        Uint8List.fromList(entries.first.content as List<int>),
      );
    }
    if (bytes.length > subtitleImportLimit) {
      throw const FormatException('字幕檔案超過 4 MB');
    }
    return decodeSubtitle(Uint8List.fromList(bytes));
  } finally {
    client.close();
  }
}

bool _isZip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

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
