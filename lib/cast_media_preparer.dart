import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';
import 'cast_tracks.dart';
import 'subtitle_import.dart';
import 'package:dart_cast/dart_cast.dart';
import 'media_pipeline.dart';

class CastMediaPreparer {
  static Future<String> convertSubtitleToWebvtt(
    String source, {
    required String directoryPath,
    Duration position = Duration.zero,
    Map<String, String> headers = const {},
    String? decryptionKey,
    String subtitleMapIndex = '0:s:0',
    int limitBytes = subtitleImportLimit,
  }) async {
    final subtitleFile = File(p.join(directoryPath, 'selected.vtt'));
    final executor = FFmpegExecutor();
    await executor
        .run([
          '-hide_banner',
          '-loglevel',
          'error',
          '-nostdin',
          '-y',
          '-protocol_whitelist',
          'file,http,https,tcp,tls,crypto,data',
          '-rw_timeout',
          '20000000',
          if (position > Duration.zero) ...[
            '-ss',
            (position.inMilliseconds / 1000).toStringAsFixed(3),
          ],
          if (headers.isNotEmpty) ...[
            '-headers',
            '${headers.entries.map((entry) => '${entry.key}: ${entry.value}').join('\r\n')}\r\n',
          ],
          if (decryptionKey != null && decryptionKey.isNotEmpty) ...[
            '-decryption_key',
            decryptionKey,
          ],
          '-i',
          source,
          '-map',
          subtitleMapIndex,
          '-c:s',
          'webvtt',
          '-f',
          'webvtt',
          '-fs',
          '$limitBytes',
          subtitleFile.path,
        ])
        .timeout(
          const Duration(seconds: 45),
          onTimeout: () {
            throw StateError('字幕準備逾時，請關閉字幕或改用外掛文字字幕後重試');
          },
        );
    if (await subtitleFile.length() >= limitBytes) {
      throw const FormatException('字幕檔案過大');
    }
    if (!(await subtitleFile.readAsString()).trimLeft().startsWith('WEBVTT')) {
      throw const FormatException('字幕轉換失敗');
    }
    return subtitleFile.path;
  }

  CastMediaPreparer({
    required this.directory,
    required this.server,
    required this.token,
    required this.playlistUrl,
    MediaExecutor? executor,
  }) : _executor = executor ?? FFmpegExecutor();

  final Directory directory;
  final HttpServer server;
  final String token;
  final String playlistUrl;
  final MediaExecutor _executor;
  CastSubtitle? selectedSubtitle;
  Future<void>? _processing;
  Future<void>? _disposing;
  bool _processFinished = false;
  bool _processSucceeded = false;
  bool _disposed = false;

  static Future<CastMediaPreparer> start({
    required PlaybackPlan plan,
    required Duration position,
    bool waitForCompletion = false,
    bool forceCompatibleCodecs = false,
    CastTrackSelection tracks = const CastTrackSelection(),
    MediaExecutor? executor,
    Directory? temporaryRoot,
  }) async {
    final root = temporaryRoot ?? await getTemporaryDirectory();
    final directory = await root.createTemp('watcher-cast-');
    HttpServer? server;
    CastMediaPreparer? worker;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final token = List.generate(
        32,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      worker = CastMediaPreparer(
        directory: directory,
        server: server,
        token: token,
        playlistUrl: 'http://127.0.0.1:${server.port}/$token/index.m3u8',
        executor: executor,
      );
      server.listen(worker._serve);
      var resolved = const CastResolvedTracks(null, null);
      if (tracks.requiresPreparation) {
        final executor = worker._executor;
        final probe = executor is FFmpegExecutor
            ? await executor.probePlayback(plan)
            : await executor.probe(plan.url, decryptionKey: plan.decryptionKey);
        resolved = tracks.resolve(
          probe,
          plan.session,
          routeIndex: plan.routeIndex,
        );
        if (resolved.subtitle != null || tracks.externalSubtitle != null) {
          final external = tracks.externalSubtitle;
          String source = plan.url;
          if (external != null) {
            if (utf8.encode(external).length >= subtitleImportLimit) {
              throw const FormatException('字幕檔案過大');
            }
            final extension = external.trimLeft().startsWith('WEBVTT')
                ? 'vtt'
                : external.contains('[Script Info]')
                ? 'ass'
                : 'srt';
            source = p.join(directory.path, 'source-subtitle.$extension');
            await File(source).writeAsString(external, flush: true);
          }
          await CastMediaPreparer.convertSubtitleToWebvtt(
            source,
            directoryPath: directory.path,
            position: position,
            headers: plan.headers,
            decryptionKey: plan.decryptionKey.isNotEmpty
                ? plan.decryptionKey
                : null,
            subtitleMapIndex: '0:s:${external == null ? resolved.subtitle : 0}',
          );
          worker.selectedSubtitle = CastSubtitle(
            url: 'http://127.0.0.1:${server.port}/$token/selected.vtt',
            label: '選取字幕',
            language: tracks.subtitle?.language ?? '',
            format: 'vtt',
          );
        }
      }
      final output = p.join(directory.path, 'index.m3u8');
      final segmentPattern = p.join(directory.path, 'segment-%06d.ts');
      final args = <String>[
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        '-protocol_whitelist',
        'file,http,https,tcp,tls,crypto,data',
        '-rw_timeout',
        '20000000',
        if (position > Duration.zero) ...[
          '-ss',
          (position.inMilliseconds / 1000).toStringAsFixed(3),
        ],
        if (plan.headers.isNotEmpty) ...[
          '-headers',
          '${plan.headers.entries.map((entry) => '${entry.key}: ${entry.value}').join('\r\n')}\r\n',
        ],
        if (plan.decryptionKey.isNotEmpty) ...[
          '-decryption_key',
          plan.decryptionKey,
        ],
        '-fflags',
        '+igndts',
        '-i',
        plan.url,
        '-map',
        forceCompatibleCodecs ? '0:v:0' : '0:v:0?',
        if (tracks.mute)
          '-an'
        else ...[
          '-map',
          resolved.audio == null ? '0:a:0?' : '0:a:${resolved.audio}',
        ],
        '-sn',
        '-dn',
        if (forceCompatibleCodecs) ...[
          '-c:v',
          'libx264',
          '-preset',
          'ultrafast',
          '-profile:v',
          'high',
          '-level:v',
          '4.1',
          '-pix_fmt',
          'yuv420p',
          '-c:a',
          'aac',
          '-b:a',
          '128k',
          '-ac',
          '2',
        ] else ...[
          '-c:v',
          'copy',
          '-c:a',
          'aac',
          '-b:a',
          '192k',
        ],
        '-avoid_negative_ts',
        'make_zero',
        '-f',
        'hls',
        '-hls_time',
        '2',
        '-hls_list_size',
        '0',
        '-hls_playlist_type',
        waitForCompletion ? 'vod' : 'event',
        '-hls_flags',
        'independent_segments+temp_file',
        '-hls_segment_filename',
        segmentPattern,
        output,
      ];
      final active = worker;
      active._processing = active._executor
          .run(args, duration: plan.duration.inMilliseconds / 1000)
          .then((_) {
            active._processSucceeded = true;
          })
          .catchError((Object _) {
            active._processSucceeded = false;
          })
          .whenComplete(() {
            active._processFinished = true;
          });
      final deadline = DateTime.now().add(
        waitForCompletion ? _vodPrepareTimeout : _livePrepareTimeout,
      );
      while (DateTime.now().isBefore(deadline)) {
        if (worker._disposed) throw StateError('投放前處理已取消');
        if (worker._processFinished && waitForCompletion) {
          if (!worker._processSucceeded) {
            throw StateError('加密影片轉換未完整，電視無法播放完整劇集');
          }
          if (!worker._hasCompletePlaylist(plan.duration)) {
            throw StateError('加密影片播放清單不完整，已避免播放缺漏片段');
          }
          return worker;
        }
        if (worker._hasReadySegments(minimumCount: 3) ||
            (worker._processFinished && worker._hasReadySegments())) {
          if (worker._processFinished && !worker._processSucceeded) {
            throw StateError('加密影片轉換未完整，電視無法播放完整劇集');
          }
          return worker;
        }
        if (worker._processFinished) {
          throw StateError('加密影片轉換失敗，電視無法解碼此串流');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw TimeoutException('加密影片準備逾時');
    } catch (_) {
      if (worker != null) {
        await worker.dispose();
      } else {
        await server?.close(force: true);
        await directory.delete(recursive: true).catchError((_) => directory);
      }
      rethrow;
    }
  }

  static const Duration _vodPrepareTimeout = Duration(minutes: 3);
  static const Duration _livePrepareTimeout = Duration(seconds: 45);

  bool _hasCompletePlaylist(Duration expectedDuration) {
    final playlist = File(p.join(directory.path, 'index.m3u8'));
    if (!playlist.existsSync() || playlist.lengthSync() == 0) return false;
    final lines = playlist.readAsLinesSync();
    if (!lines.any((line) => line.trim() == '#EXT-X-ENDLIST')) return false;
    var segmentCount = 0;
    var totalSeconds = 0.0;
    for (final line in lines) {
      final value = line.trim();
      if (value.startsWith('#EXTINF:')) {
        totalSeconds +=
            double.tryParse(value.substring(8).split(',').first) ?? 0;
        continue;
      }
      if (value.isEmpty || value.startsWith('#')) continue;
      final segment = File(p.join(directory.path, value));
      if (!segment.existsSync() || segment.lengthSync() == 0) return false;
      segmentCount++;
    }
    if (segmentCount == 0) return false;
    return expectedDuration <= Duration.zero ||
        totalSeconds >= expectedDuration.inSeconds * 0.8;
  }

  bool _hasReadySegments({int minimumCount = 1}) {
    final playlist = File(p.join(directory.path, 'index.m3u8'));
    if (!playlist.existsSync() || playlist.lengthSync() == 0) return false;
    var readySegments = 0;
    for (final line in playlist.readAsLinesSync()) {
      final name = line.trim();
      if (name.isEmpty || name.startsWith('#')) continue;
      final segment = File(p.join(directory.path, name));
      if (segment.existsSync() && segment.lengthSync() > 0) readySegments++;
    }
    return readySegments >= minimumCount;
  }

  Future<void> _serve(HttpRequest request) async {
    final parts = request.uri.pathSegments;
    if ((request.method != 'GET' && request.method != 'HEAD') ||
        parts.length != 2 ||
        parts.first != token ||
        p.basename(parts.last) != parts.last) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    final file = File(p.join(directory.path, parts.last));
    if (!await file.exists()) {
      request.response.statusCode = HttpStatus.notFound;
      await request.response.close();
      return;
    }
    request.response.headers.set(
      HttpHeaders.contentTypeHeader,
      parts.last.endsWith('.vtt')
          ? 'text/vtt; charset=utf-8'
          : parts.last.endsWith('.m3u8')
          ? 'application/vnd.apple.mpegurl'
          : 'video/mp2t',
    );
    request.response.headers.set(HttpHeaders.cacheControlHeader, 'no-store');
    if (request.method == 'HEAD') {
      request.response.contentLength = await file.length();
      await request.response.close();
      return;
    }
    await request.response.addStream(file.openRead());
    await request.response.close();
  }

  Future<void> dispose() =>
      _disposing ??= _dispose().catchError((Object error, StackTrace stack) {
        _disposing = null;
        Error.throwWithStackTrace(error, stack);
      });

  Future<void> _dispose() async {
    _disposed = true;
    await _executor.cancel();
    await waitForMediaTasks(_executor);
    await _processing;
    await server.close(force: true);
    await directory.delete(recursive: true).catchError((_) => directory);
  }
}
