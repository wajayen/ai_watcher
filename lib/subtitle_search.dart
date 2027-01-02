import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:path/path.dart' as p;
import 'package:rar/rar.dart';

import 'subtitle_import.dart';
import 'l10n.dart';

const subtitleSearchUserAgent =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';
const subtitleSearchArchiveLimit = 16 * 1024 * 1024;
const subtitleSubhdDomains = <String>[
  'subhd.tv',
  'subhd.cc',
  'subhd.one',
  'subhd.me',
];
final subtitleCodePattern = RegExp(r'[A-Za-z]{2,6}-\d{2,5}');
final subtitleArchivePattern = RegExp(r'\.(zip|rar|7z)$', caseSensitive: false);
const subtitleRedirectLimit = 4;

/// 依序提供番號、站內編號、集數片段名稱與完整片名作為搜尋關鍵字。
List<String> subtitleKeywords(
  String title, {
  String? sourceId,
  List<String> fragments = const [],
}) {
  final keywords = <String>[];
  void add(String raw) {
    final value = raw.trim();
    if (value.isEmpty || keywords.contains(value)) return;
    keywords.add(value);
  }

  final trimmed = title.trim();
  final code = subtitleCodePattern.firstMatch(trimmed)?.group(0);
  add(code ?? '');
  if (code != null) {
    // 完整編號常回 0 條，補上字母前綴讓站源做模糊匹配（SSIS-001 -> SSIS）。
    final prefix = RegExp(r'^[A-Za-z]{2,6}-').firstMatch(code)?.group(0);
    add(prefix ?? '');
    add(code.replaceAll('-', ''));
  }
  if (code == null && trimmed.length > 6) {
    // 無編號的中文長標題改用前綴模糊搜尋，避免整串字面比對命中率過低。
    add(trimmed.substring(0, 6));
  }
  add(trimmed);
  for (final fragment in fragments) {
    add(fragment);
  }
  add(sourceId ?? '');
  return keywords;
}

class SubtitleCandidate {
  const SubtitleCandidate({
    required this.site,
    required this.title,
    required this.format,
    required this.languages,
    required this.downloadUrl,
    this.subhdSid,
    this.prefetchedBytes,
  });

  final String site;
  final String title;
  final String format;
  final String languages;
  final String downloadUrl;
  final String? subhdSid;
  final Uint8List? prefetchedBytes;
}

class SubtitleSearchOutcome {
  const SubtitleSearchOutcome({
    required this.candidates,
    required this.notes,
    this.query = '',
  });

  final List<SubtitleCandidate> candidates;
  final List<String> notes;
  final String query;
}

Future<SubtitleSearchOutcome> searchSubtitles(List<String> queries) async {
  final candidates = <SubtitleCandidate>[];
  final notes = <String>[];
  var usedQuery = '';
  for (final raw in queries) {
    final query = raw.trim();
    if (query.isEmpty) continue;
    final attempt = <SubtitleCandidate>[];
    final attemptNotes = <String>[];
    await _searchAssrt(query, attempt, attemptNotes);
    if (attempt.isEmpty) await _searchSubhd(query, attempt, attemptNotes);
    if (attempt.isEmpty) {
      notes.addAll(attemptNotes);
      continue;
    }
    usedQuery = query;
    final relevant = attempt
        .where((item) => _isRelevant(item, queries))
        .toList();
    if (relevant.isEmpty) {
      if (attempt.isNotEmpty) {
        final fallback = attempt.take(4).toList()
          ..sort((a, b) => _rank(a, query) - _rank(b, query));
        notes.add('關鍵字「$query」無標題完全相符的字幕，已保留最接近的 ${fallback.length} 個候選');
        candidates.addAll(fallback);
        usedQuery = query;
        break;
      }
      notes.add('關鍵字「$query」在所有站源都找不到標題相符的字幕');
      continue;
    }
    final selected = relevant;
    selected.sort((a, b) => _rank(a, query) - _rank(b, query));
    candidates.addAll(selected);
    break;
  }
  if (candidates.isEmpty && notes.isEmpty) {
    notes.add('番號、站內編號與片名都找不到相符字幕');
  }
  return SubtitleSearchOutcome(
    candidates: candidates,
    notes: notes.toSet().toList(),
    query: usedQuery,
  );
}

/// 與任一關鍵字相符（忽略大小寫與空白）視為相關。
bool _isRelevant(SubtitleCandidate candidate, List<String> keywords) {
  final normalized = SubtitleText.normalize(
    candidate.title,
  ).replaceAll(RegExp(r'\s+'), '');
  if (normalized.isEmpty) return false;
  final path = SubtitleText.normalize(Uri.parse(candidate.downloadUrl).path);
  return keywords.any((keyword) {
    final value = SubtitleText.normalize(
      keyword,
    ).replaceAll(RegExp(r'\s+'), '');
    return value.isNotEmpty &&
        (normalized.contains(value) || path.contains(value));
  });
}

/// 排序：標題含關鍵字最優先，其次依副檔名與語言好壞。
int _rank(SubtitleCandidate candidate, String query) {
  final matchBonus =
      SubtitleText.normalize(
        candidate.title,
      ).contains(SubtitleText.normalize(query))
      ? (subtitleCodePattern.hasMatch(query) ? -40 : -20)
      : 0;
  return matchBonus +
      _subtitlePriority(candidate.title) -
      _subtitlePriority(candidate.languages);
}

Future<String> _fetchHtml(
  HttpClient client,
  String url, {
  String? referer,
}) async {
  var target = Uri.parse(url);
  for (var hop = 0; hop <= subtitleRedirectLimit; hop++) {
    final request = await client
        .getUrl(target)
        .timeout(const Duration(seconds: 20));
    request.headers.set('User-Agent', subtitleSearchUserAgent);
    if (referer != null) request.headers.set('Referer', referer);
    final response = await request.close();
    if (response.statusCode >= 301 && response.statusCode <= 308) {
      final location = response.headers.value('location');
      if (location == null || location.isEmpty) break;
      target = target.resolve(location);
      continue;
    }
    if (response.statusCode != 200) return 'HTTP ${response.statusCode}';
    return await response
        .transform(const Utf8Decoder(allowMalformed: true))
        .join();
  }
  return 'HTTP 重導向超出上限';
}

Future<void> _searchAssrt(
  String query,
  List<SubtitleCandidate> candidates,
  List<String> notes,
) async {
  final client = HttpClient();
  try {
    final body = await _fetchHtml(
      client,
      'https://assrt.net/sub/?searchword=${Uri.encodeComponent(query)}',
    );
    if (body.startsWith('HTTP ')) {
      notes.add('射手網搜尋回傳 $body');
      return;
    }
    candidates.addAll(_parseAssrt(body).take(12));
    if (candidates.isEmpty) notes.add('射手網找不到相符的字幕');
  } catch (error) {
    notes.add('射手網搜尋失敗：$error');
  } finally {
    client.close();
  }
}

/// 射手網以 class="subitem" 分塊，標題內含高亮 span，需先剝掉標籤再取文字。
List<SubtitleCandidate> _parseAssrt(String html) {
  final candidates = <SubtitleCandidate>[];
  for (final block in html.split('class="subitem"').skip(1)) {
    if (block.contains('style="display:none;"')) continue;
    final download = RegExp(
      r"location\.href='(/download/[^']+\.(?:zip|rar|7z))'",
      caseSensitive: false,
    ).firstMatch(block);
    if (download == null) continue;
    final title =
        RegExp(
          r'class="introtitle"[^>]*title="([^"]*)"',
        ).firstMatch(block)?.group(1) ??
        '';
    final format =
        RegExp(r'格式：\s*([^<]*)').firstMatch(block)?.group(1)?.trim() ?? '';
    final languages =
        RegExp(r'语言：\s*([^<]*)').firstMatch(block)?.group(1)?.trim() ?? '';
    if (title.isEmpty && format.isEmpty && languages.isEmpty) continue;
    candidates.add(
      SubtitleCandidate(
        site: '射手網',
        title: _plainText(title),
        format: _plainText(format),
        languages: _plainText(languages),
        downloadUrl: 'https://assrt.net${download.group(1)}',
      ),
    );
  }
  return candidates;
}

String _plainText(String raw) => raw
    .replaceAll(RegExp(r'<[^>]*>'), ' ')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll(RegExp(r'[\x00-\x1f]'), ' ')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();

Future<void> _searchSubhd(
  String query,
  List<SubtitleCandidate> candidates,
  List<String> notes,
) async {
  final client = HttpClient();
  try {
    for (final domain in subtitleSubhdDomains) {
      final body = await _fetchHtml(
        client,
        'https://$domain/search/${Uri.encodeComponent(query)}',
      );
      if (body.startsWith('HTTP ')) {
        notes.add('SubHD $domain 搜尋回傳 $body');
        continue;
      }
      final blocks = _parseSubhd(body).take(8).toList();
      if (blocks.isEmpty) {
        notes.add('SubHD $domain 找不到相符的字幕');
        continue;
      }
      for (final block in blocks) {
        try {
          candidates.add(await _subhdCandidate(client, domain, block));
        } catch (error) {
          notes.add('SubHD ${block.title} 下載前處理失敗：$error');
        }
        if (candidates.isNotEmpty) return;
      }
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
        title: _plainText(title),
        fileName: _plainText(fileName),
        format: _plainText(format),
        languages: _plainText(languages),
        detailUrl: 'https://subhd.tv/a/${detail.group(1)}',
      ),
    );
  }
  return blocks;
}

Future<SubtitleCandidate> _subhdCandidate(
  HttpClient client,
  String domain,
  _SubhdBlock block,
) async {
  final detailUrl = 'https://$domain${Uri.parse(block.detailUrl).path}';
  final detailRequest = await client
      .getUrl(Uri.parse(detailUrl))
      .timeout(const Duration(seconds: 20));
  detailRequest.headers.set('User-Agent', subtitleSearchUserAgent);
  final detailResponse = await detailRequest.close();
  if (detailResponse.statusCode != 200) {
    throw FormatException('詳情頁 HTTP ${detailResponse.statusCode}');
  }
  final cookieParts = <String>[];
  detailResponse.headers.forEach((name, values) {
    if (name.toLowerCase() != 'set-cookie') return;
    for (final value in values) {
      final first = value.split(';').first.trim();
      if (first.isNotEmpty) cookieParts.add(first);
    }
  });
  var cookieHeader = cookieParts.join('; ');
  final detailHtml = await detailResponse
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  final sid = RegExp(r'data-sid="([^"]+)"').firstMatch(detailHtml)?.group(1);
  if (sid == null || sid.isEmpty) throw const FormatException('找不到下載 ID');
  final prepare = await client
      .openUrl('POST', Uri.parse('https://$domain/api/sub/prepare-download'))
      .timeout(const Duration(seconds: 20));
  prepare.headers.set('User-Agent', subtitleSearchUserAgent);
  prepare.headers.set('Content-Type', 'application/json; charset=utf-8');
  prepare.headers.set('Referer', detailUrl);
  if (cookieHeader.isNotEmpty) {
    prepare.headers.set('Cookie', cookieHeader);
  }
  prepare.write('{"sid":"$sid"}');
  final prepareResponse = await prepare.close();
  final body = await prepareResponse
      .transform(const Utf8Decoder(allowMalformed: true))
      .join();
  if (prepareResponse.statusCode != 200) {
    throw FormatException('下載準備 HTTP ${prepareResponse.statusCode}');
  }
  prepareResponse.headers.forEach((name, values) {
    if (name.toLowerCase() != 'set-cookie') return;
    for (final value in values) {
      final first = value.split(';').first.trim();
      if (first.isEmpty) continue;
      cookieHeader = cookieHeader.isEmpty ? first : '$cookieHeader; $first';
    }
  });
  final url = RegExp(r'"url"\s*:\s*"(/down/[^"]+)"').firstMatch(body)?.group(1);
  if (url == null) throw const FormatException('下載準備未回傳連結');
  final fileRequest = await client
      .getUrl(Uri.parse('https://$domain$url'))
      .timeout(const Duration(seconds: 30));
  fileRequest.headers.set('User-Agent', subtitleSearchUserAgent);
  fileRequest.headers.set('Referer', detailUrl);
  fileRequest.headers.set('Accept', '*/*');
  fileRequest.headers.set('Sec-Fetch-Dest', 'document');
  fileRequest.headers.set('Sec-Fetch-Mode', 'navigate');
  if (cookieHeader.isNotEmpty) {
    fileRequest.headers.set('Cookie', cookieHeader);
  }
  final fileResponse = await fileRequest.close();
  if (fileResponse.statusCode == 403) {
    final edgeBytes = await _edgeFetchBinary('https://$domain$url', detailUrl);
    if (edgeBytes != null) {
      return SubtitleCandidate(
        site: 'SubHD',
        title: block.title.isEmpty ? block.fileName : block.title,
        format: block.format,
        languages: block.languages,
        downloadUrl: 'https://$domain$url',
        subhdSid: sid,
        prefetchedBytes: edgeBytes,
      );
    }
    throw const FormatException('SubHD 下載被 Cloudflare 攔截（HTTP 403）');
  }
  if (fileResponse.statusCode != 200) {
    throw FormatException('下載回傳 HTTP ${fileResponse.statusCode}');
  }
  return SubtitleCandidate(
    site: 'SubHD',
    title: block.title.isEmpty ? block.fileName : block.title,
    format: block.format,
    languages: block.languages,
    downloadUrl: 'https://$domain$url',
    subhdSid: sid,
  );
}

Future<String> downloadSubtitle(SubtitleCandidate candidate) async {
  final client = HttpClient();
  try {
    var target = Uri.parse(candidate.downloadUrl);
    Uint8List? bytes;
    for (var hop = 0; hop <= subtitleRedirectLimit; hop++) {
      final request = await client
          .getUrl(target)
          .timeout(const Duration(seconds: 30));
      request.headers.set('User-Agent', subtitleSearchUserAgent);
      request.headers.set(
        'Referer',
        candidate.site == 'SubHD'
            ? 'https://${Uri.parse(candidate.downloadUrl).host}/'
            : 'https://assrt.net/sub/',
      );
      request.headers.set('Accept', '*/*');
      final response = await request.close();
      if (response.statusCode >= 301 && response.statusCode <= 308) {
        final location = response.headers.value('location');
        if (location == null || location.isEmpty) break;
        target = target.resolve(location);
        continue;
      }
      if (response.statusCode != 200) {
        throw FormatException(
          '${candidate.site} 下載回傳 HTTP ${response.statusCode}',
        );
      }
      final builder = BytesBuilder(copy: true);
      await for (final chunk in response) {
        if (builder.length > subtitleSearchArchiveLimit) {
          throw const FormatException('字幕壓縮檔超過 16 MB');
        }
        builder.add(chunk);
      }
      bytes = builder.takeBytes();
      break;
    }
    if (bytes == null) {
      final prefetched = candidate.prefetchedBytes;
      if (prefetched == null) throw const FormatException('下載重導向超出上限');
      bytes = prefetched;
    }
    if (_isRar(bytes)) return await _decodeRar(bytes, candidate.downloadUrl);
    if (_isZip(bytes)) {
      final archive = ZipDecoder().decodeBytes(bytes);
      final entries = archive.files
          .where(
            (file) => !file.isDirectory && file.size <= subtitleImportLimit,
          )
          .toList();
      if (entries.isEmpty) throw const FormatException('壓縮檔內沒有可解析的字幕檔');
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
    return decodeSubtitle(bytes);
  } finally {
    client.close();
  }
}

/// Windows 上以無頭 Edge 走 CDP 頁內 fetch 繞過 Cloudflare 攔截。
Future<Uint8List?> _edgeFetchBinary(String url, String referer) async {
  if (!Platform.isWindows) return null;
  const candidates = <String>[
    r'C:\ai\sdk\chrome-for-testing\chrome-win64\chrome.exe',
    r'C:\Program Files\Google\Chrome\Application\chrome.exe',
    r'C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe',
    r'C:\Program Files\Microsoft\Edge\Application\msedge.exe',
  ];
  String? edgePath;
  for (final candidate in candidates) {
    if (await File(candidate).exists()) {
      edgePath = candidate;
      break;
    }
  }
  if (edgePath == null) return null;
  final profileDir = await Directory.systemTemp.createTemp('watcher-edge-sub');
  final port = 33000 + DateTime.now().millisecondsSinceEpoch % 9000;
  final process = await Process.start(edgePath, <String>[
    '--remote-debugging-port=$port',
    '--remote-allow-origins=*',
    '--user-data-dir=${profileDir.path}',
    '--window-position=-32000,-32000',
    '--no-first-run',
    'about:blank',
  ], mode: ProcessStartMode.detached);
  try {
    String? wsUrl;
    for (var attempt = 0; attempt < 20 && wsUrl == null; attempt++) {
      await Future<void>.delayed(const Duration(seconds: 2));
      try {
        final listRequest = await HttpClient()
            .getUrl(Uri.parse('http://127.0.0.1:$port/json/list'))
            .timeout(const Duration(seconds: 5));
        final listResponse = await listRequest.close();
        final listBody = await listResponse
            .transform(const Utf8Decoder(allowMalformed: true))
            .join();
        wsUrl = RegExp(
          r'"webSocketDebuggerUrl"\s*:\s*"(ws://[^"]+)"',
        ).firstMatch(listBody)?.group(1);
      } catch (_) {}
    }
    if (wsUrl == null) return null;
    final socket = await WebSocket.connect(
      wsUrl,
    ).timeout(const Duration(seconds: 10));
    try {
      socket.add(
        jsonEncode({
          'id': 1,
          'method': 'Page.navigate',
          'params': {'url': referer},
        }),
      );
      await Future<void>.delayed(const Duration(seconds: 6));
      final expression = <String>[
        '(async () => {',
        '  const r = await fetch(',
        jsonEncode(url),
        ', {credentials: "include"});',
        '  if (r.status !== 200) return "HTTP " + r.status;',
        '  const buf = new Uint8Array(await r.arrayBuffer());',
        '  let chunk = "";',
        '  for (let i = 0; i < buf.length; i += 8192) {',
        '    chunk += String.fromCharCode.apply(null, Array.from(buf.subarray(i, i + 8192)));',
        '  }',
        '  return "B64:" + btoa(chunk);',
        '})()',
      ].join('\n');
      socket.add(
        jsonEncode({
          'id': 2,
          'method': 'Runtime.evaluate',
          'params': {
            'expression': expression,
            'returnByValue': true,
            'awaitPromise': true,
          },
        }),
      );
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (DateTime.now().isBefore(deadline)) {
        final message = await socket.first.timeout(const Duration(seconds: 60));
        if (message is! Map || message['id'] != 2) continue;
        final value = message['result']?['result']?['value'];
        if (value is! String || !value.startsWith('B64:')) return null;
        return base64.decode(value.substring(4));
      }
      return null;
    } finally {
      await socket.close();
    }
  } finally {
    process.kill();
    await profileDir.delete(recursive: true);
  }
}

bool _isZip(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x50 &&
    bytes[1] == 0x4b &&
    bytes[2] == 0x03 &&
    bytes[3] == 0x04;

bool _isRar(Uint8List bytes) =>
    bytes.length >= 4 &&
    bytes[0] == 0x52 &&
    bytes[1] == 0x61 &&
    bytes[2] == 0x72 &&
    bytes[3] == 0x21;

Future<String> _decodeRar(Uint8List bytes, String downloadUrl) async {
  final directory = await Directory.systemTemp.createTemp('watcher-subtitle');
  try {
    final suffix = Uri.parse(downloadUrl).pathSegments.last;
    final archiveFile = File(p.join(directory.path, 'subtitle$suffix'));
    await archiveFile.writeAsBytes(bytes);
    await _extractRar(archiveFile.path, directory.path);
    final entries = await Directory(
      directory.path,
    ).list(recursive: true).toList();
    final files = entries
        .whereType<File>()
        .where(
          (file) => !subtitleArchivePattern.hasMatch(p.basename(file.path)),
        )
        .toList();
    files.sort(
      (a, b) =>
          _subtitlePriority(p.basename(a.path)) -
          _subtitlePriority(p.basename(b.path)),
    );
    final usable = files
        .where((file) => file.lengthSync() <= subtitleImportLimit)
        .toList();
    if (usable.isEmpty) throw const FormatException('RAR 內沒有可解析的字幕檔');
    return decodeSubtitle(await usable.first.readAsBytes());
  } finally {
    await directory.delete(recursive: true);
  }
}

Future<bool> _directoryHasFiles(String path) async {
  try {
    final entries = await Directory(path).list(recursive: true).toList();
    return entries.isNotEmpty;
  } catch (_) {
    return false;
  }
}

Future<void> _extractRar(String rarPath, String destination) async {
  if (Platform.isWindows) {
    final sevenZip = File(r'C:\Program Files\7-Zip\7z.exe');
    if (await sevenZip.exists()) {
      final zip = await Process.run(sevenZip.path, [
        'x',
        '-y',
        '-o$destination',
        rarPath,
      ]);
      if (zip.exitCode == 0 && await _directoryHasFiles(destination)) {
        return;
      }
    }
    final result = await Process.run('tar', [
      '-xf',
      rarPath,
      '-C',
      destination,
    ]);
    if (result.exitCode != 0 && !await _directoryHasFiles(destination)) {
      throw FormatException(
        'RAR 解壓失敗（7-Zip 與 tar 均無法解開，tar 結束碼 ${result.exitCode}）',
      );
    }
    return;
  }
  final listed = await Rar.listRarContents(rarFilePath: rarPath);
  if (listed['success'] != true) {
    throw FormatException('RAR 列表失敗：${listed['message']}');
  }
  final extracted = await Rar.extractRarFile(
    rarFilePath: rarPath,
    destinationPath: destination,
  );
  if (extracted['success'] != true) {
    throw FormatException('RAR 解壓失敗：${extracted['message']}');
  }
}

int _subtitlePriority(String name) {
  final lower = name.toLowerCase();
  var score = 0;
  if (lower.endsWith('.srt')) score -= 10;
  if (lower.endsWith('.ass')) score -= 5;
  if (lower.endsWith('.ssa')) score -= 4;
  if (lower.endsWith('.vtt')) score -= 3;
  if (lower.contains('chs&eng') || lower.contains('cht&eng')) score -= 4;
  if (lower.contains('chs') || lower.contains('cht')) score -= 2;
  if (lower.contains('eng')) score -= 1;
  return score;
}
