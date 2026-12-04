import 'dart:async';
import 'dart:io';
import 'dart:math';

import 'package:dart_cast/dart_cast.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'models.dart';

enum CastPhase {
  idle,
  discovering,
  connecting,
  loading,
  playing,
  paused,
  buffering,
  failed,
}

class CastController extends ChangeNotifier {
  CastController._();

  static final CastController current = CastController._();
  static const _deviceChannel = MethodChannel('duanju/device');

  CastService? _service;
  CastSession? _session;
  CastDevice? _device;
  StreamSubscription<List<CastDevice>>? _discovery;
  StreamSubscription<SessionState>? _sessionUpdates;
  _CastTransmuxer? _transmuxer;
  bool _scanning = false;
  bool _connecting = false;
  CastPhase _phase = CastPhase.idle;
  Object? _discoveryError;
  Object? _playbackError;
  bool _disposed = false;

  CastSession? get session => _session;
  CastDevice? get device => _device;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  Object? get discoveryError => _discoveryError;
  Object? get playbackError => _playbackError;
  CastPhase get phase => _phase;
  bool get isCasting => _session != null;

  CastService get _castService => _service ??= CastService(
    discoveryProviders: [
      DlnaDiscoveryProvider(),
      ChromecastDiscoveryProvider(),
    ],
    sessionFactory: (device) => switch (device.protocol) {
      CastProtocol.chromecast => ChromecastSession(device: device),
      CastProtocol.dlna => DlnaSession.fromDevice(device),
      CastProtocol.airplay => throw UnsupportedError('不支援 AirPlay 投放'),
    },
  );

  List<CastDevice> devices = const [];

  Future<void> discover() async {
    await _discovery?.cancel();
    _discovery = null;
    devices = const [];
    _discoveryError = null;
    _scanning = true;
    _phase = CastPhase.discovering;
    notifyListeners();
    if (Platform.isAndroid) {
      try {
        await _deviceChannel.invokeMethod<void>('castMulticastLock', {
          'enabled': true,
        });
      } on PlatformException catch (error) {
        _discoveryError = error;
      }
    }
    final done = Completer<void>();
    _discovery = _castService
        .startDiscovery(
          protocols: {CastProtocol.chromecast, CastProtocol.dlna},
          timeout: const Duration(seconds: 10),
        )
        .listen(
          (found) {
            devices = found;
            notifyListeners();
          },
          onError: (Object error) {
            _discoveryError = error;
            notifyListeners();
          },
          onDone: () {
            _discovery = null;
            _scanning = false;
            if (_session == null) _phase = CastPhase.idle;
            unawaited(_releaseMulticastLock());
            notifyListeners();
            if (!done.isCompleted) done.complete();
          },
          cancelOnError: false,
        );
    try {
      await done.future.timeout(const Duration(seconds: 12));
    } on TimeoutException {
      _castService.stopDiscovery();
      await _discovery?.cancel();
      _discovery = null;
      _scanning = false;
      if (_session == null) _phase = CastPhase.idle;
      await _releaseMulticastLock();
      notifyListeners();
    }
  }

  Future<void> _releaseMulticastLock() async {
    if (!Platform.isAndroid) return;
    try {
      await _deviceChannel.invokeMethod<void>('castMulticastLock', {
        'enabled': false,
      });
    } on PlatformException {
      return;
    }
  }

  Future<void> cast(
    CastDevice device,
    PlaybackPlan plan, {
    required String title,
    required Duration position,
    required Duration duration,
  }) async {
    if (_connecting) throw StateError('投放連線正在進行');
    _connecting = true;
    _phase = CastPhase.connecting;
    _playbackError = null;
    notifyListeners();
    _CastTransmuxer? prepared;
    CastSession? connectingSession;
    try {
      final session = await _castService.connect(device);
      connectingSession = session;
      _session = session;
      _device = device;
      _phase = CastPhase.loading;
      await _sessionUpdates?.cancel();
      _sessionUpdates = session.stateStream.listen((state) {
        if (!identical(_session, session)) return;
        switch (state) {
          case SessionState.connecting:
          case SessionState.connected:
            _phase = CastPhase.connecting;
          case SessionState.loading:
            _phase = CastPhase.loading;
          case SessionState.playing:
            _phase = CastPhase.playing;
          case SessionState.paused:
            _phase = CastPhase.paused;
          case SessionState.buffering:
            _phase = CastPhase.buffering;
          case SessionState.idle:
            _phase = CastPhase.idle;
          case SessionState.disconnected:
            _phase = CastPhase.idle;
            _session = null;
            _device = null;
            final updates = _sessionUpdates;
            _sessionUpdates = null;
            unawaited(updates?.cancel());
            final transmuxer = _transmuxer;
            _transmuxer = null;
            unawaited(transmuxer?.dispose());
        }
        notifyListeners();
      });
      final path = Uri.tryParse(plan.url)?.path.toLowerCase() ?? '';
      var mediaUrl = plan.url;
      var mediaType = _mediaType(path);
      var mediaHeaders = plan.headers;
      var startPosition = position > Duration.zero ? position : null;
      var knownDuration = duration > Duration.zero ? duration : null;
      if (plan.decryptionKey.isNotEmpty) {
        prepared = await _CastTransmuxer.start(plan: plan, position: position);
        mediaUrl = prepared.playlistUrl;
        mediaType = CastMediaType.hls;
        mediaHeaders = const {};
        startPosition = null;
        knownDuration = duration > position ? duration - position : null;
      }
      final uri = Uri.tryParse(mediaUrl);
      final localFile =
          plan.local &&
          prepared == null &&
          uri != null &&
          uri.scheme != 'http' &&
          uri.scheme != 'https' &&
          uri.scheme != 'content';
      final media = localFile
          ? CastMedia.file(
              filePath: uri.scheme == 'file' ? uri.toFilePath() : mediaUrl,
              type: mediaType,
              title: title,
              startPosition: startPosition,
              duration: knownDuration,
            )
          : CastMedia(
              url: mediaUrl,
              type: mediaType,
              httpHeaders: mediaHeaders,
              title: title,
              startPosition: startPosition,
              duration: knownDuration,
            );
      await session.loadMedia(media);
      if (!identical(_session, session) ||
          session.state == SessionState.disconnected ||
          session.state == SessionState.idle) {
        throw StateError('投放裝置未建立有效的播放工作階段');
      }
      await _transmuxer?.dispose();
      _transmuxer = prepared;
      prepared = null;
    } catch (error) {
      _playbackError = error;
      _phase = CastPhase.failed;
      final active = _castService.activeSession;
      if (active != null) {
        try {
          await active.disconnect();
        } catch (_) {
          _service?.stopDiscovery();
        }
      }
      await prepared?.dispose();
      await _sessionUpdates?.cancel();
      _sessionUpdates = null;
      if (identical(_session, connectingSession)) {
        _session = null;
        _device = null;
      }
      rethrow;
    } finally {
      _connecting = false;
      notifyListeners();
    }
  }

  CastMediaType _mediaType(String path) {
    if (path.endsWith('.mp4') || path.endsWith('.m4v')) {
      return CastMediaType.mp4;
    }
    if (path.endsWith('.mkv')) return CastMediaType.mkv;
    if (path.endsWith('.ts')) return CastMediaType.mpegTs;
    return CastMediaType.hls;
  }

  CastSession _activePlaybackSession() {
    final active = _session;
    if (active == null ||
        !{
          SessionState.playing,
          SessionState.paused,
          SessionState.buffering,
        }.contains(active.state)) {
      throw StateError('投放裝置尚未載入有效影片，請等待影片載入完成');
    }
    return active;
  }

  Future<void> play() async {
    await _activePlaybackSession().play();
  }

  Future<void> pause() async {
    await _activePlaybackSession().pause();
  }

  Future<void> stop() async {
    final active = _session;
    await _sessionUpdates?.cancel();
    _sessionUpdates = null;
    _session = null;
    _device = null;
    _phase = CastPhase.idle;
    notifyListeners();
    try {
      if (active != null) {
        await active.stop();
        await active.disconnect();
      }
    } finally {
      await _transmuxer?.dispose();
      _transmuxer = null;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _castService.stopDiscovery();
    unawaited(_discovery?.cancel());
    unawaited(_sessionUpdates?.cancel());
    unawaited(_releaseMulticastLock());
    unawaited(_service?.dispose());
    unawaited(_transmuxer?.dispose());
    _transmuxer = null;
    _service = null;
    _session = null;
    _device = null;
    _phase = CastPhase.idle;
    super.dispose();
  }
}

class _CastTransmuxer {
  _CastTransmuxer({
    required this.directory,
    required this.server,
    required this.token,
    required this.playlistUrl,
  });

  final Directory directory;
  final HttpServer server;
  final String token;
  final String playlistUrl;
  int? _sessionId;
  bool _processFinished = false;
  bool _disposed = false;

  static Future<_CastTransmuxer> start({
    required PlaybackPlan plan,
    required Duration position,
  }) async {
    final temporaryRoot = await getTemporaryDirectory();
    final directory = await temporaryRoot.createTemp('watcher-cast-');
    HttpServer? server;
    _CastTransmuxer? worker;
    try {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final token = List.generate(
        32,
        (_) => Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      worker = _CastTransmuxer(
        directory: directory,
        server: server,
        token: token,
        playlistUrl: 'http://127.0.0.1:${server.port}/$token/index.m3u8',
      );
      server.listen(worker._serve);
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
        '-decryption_key',
        plan.decryptionKey,
        '-i',
        plan.url,
        '-map',
        '0:v:0?',
        '-map',
        '0:a:0?',
        '-c:v',
        'copy',
        '-c:a',
        'copy',
        '-f',
        'hls',
        '-hls_time',
        '4',
        '-hls_list_size',
        '0',
        '-hls_playlist_type',
        'event',
        '-hls_flags',
        'independent_segments+temp_file',
        '-hls_segment_filename',
        segmentPattern,
        output,
      ];
      final run = await FFmpegKit.executeWithArgumentsAsync(args, (session) {
        worker?._processFinished = true;
      });
      worker._sessionId = run.getSessionId();
      final deadline = DateTime.now().add(const Duration(seconds: 45));
      while (DateTime.now().isBefore(deadline)) {
        if (worker._disposed) throw StateError('投放前處理已取消');
        if (worker._hasReadySegments(minimumCount: 3) ||
            (worker._processFinished && worker._hasReadySegments())) {
          return worker;
        }
        if (worker._processFinished) {
          throw StateError('加密影片轉換失敗，電視無法解碼此串流');
        }
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      throw TimeoutException('加密影片準備逾時');
    } catch (_) {
      if (worker?._sessionId case final sessionId?) {
        await FFmpegKit.cancel(sessionId).catchError((_) {});
      }
      await server?.close(force: true);
      await directory.delete(recursive: true).catchError((_) => directory);
      rethrow;
    }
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
      parts.last.endsWith('.m3u8')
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

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final sessionId = _sessionId;
    if (sessionId != null && !_processFinished) {
      await FFmpegKit.cancel(sessionId).catchError((_) {});
    }
    await server.close(force: true);
    await directory.delete(recursive: true).catchError((_) => directory);
  }
}
