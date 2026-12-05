import 'dart:async';
import 'dart:io';

import 'package:dart_cast/dart_cast.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cast_media_preparer.dart';
import 'background_downloads.dart';
import 'models.dart';
import 'native_chromecast_session.dart';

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
  CastController._() {
    CastLogger.setCallback((level, message) {
      if (message.startsWith(
        'Chromecast: RX ns=urn:x-cast:com.google.cast.media type=MEDIA_STATUS',
      )) {
        final playerState = RegExp(
          r'playerState:\s*([A-Z_]+)',
        ).firstMatch(message)?.group(1);
        if (playerState == 'IDLE') {
          final idleReason = RegExp(
            r'idleReason:\s*([A-Z_]+)',
          ).firstMatch(message)?.group(1);
          _mediaEndDetail = idleReason == null
              ? '接收器回報 IDLE，未提供停止原因'
              : '接收器回報 IDLE：$idleReason';
        }
      }
      if (level != 'WARNING' && level != 'ERROR') return;
      if (message.startsWith('Chromecast: receiver app closed (')) {
        _disconnectDetail = message
            .substring('Chromecast: receiver app closed ('.length)
            .replaceFirst(RegExp(r'\)$'), '');
      } else if (message.startsWith(
        'Chromecast: no message from the device for ',
      )) {
        final seconds = RegExp(r'for (\d+s)').firstMatch(message)?.group(1);
        _disconnectDetail = seconds == null
            ? 'Chromecast 心跳逾時，接收器沒有回覆'
            : 'Chromecast 心跳逾時（$seconds 沒有接收器回覆）';
      } else if (message.startsWith('Chromecast: socket lost')) {
        _disconnectDetail ??= 'Chromecast 控制 socket 已關閉';
      } else if (message.startsWith('Chromecast: message stream error:')) {
        _disconnectDetail = message.replaceFirst(
          'Chromecast: message stream error: ',
          'Chromecast 訊息串流錯誤：',
        );
      } else if (message.startsWith(
        'Chromecast: message stream closed unexpectedly',
      )) {
        _disconnectDetail ??= 'Chromecast 訊息串流意外結束';
      }
    });
  }

  static final CastController current = CastController._();
  final StreamController<void> _mediaCompleted =
      StreamController<void>.broadcast();
  static const _deviceChannel = MethodChannel('duanju/device');

  CastService? _service;
  CastSession? _session;
  CastDevice? _device;
  StreamSubscription<List<CastDevice>>? _discovery;
  StreamSubscription<SessionState>? _sessionUpdates;
  StreamSubscription<Duration>? _positionUpdates;
  StreamSubscription<Duration>? _durationUpdates;
  CastMediaPreparer? _transmuxer;
  CastMediaPreparer? _nextTransmuxer;
  Future<CastMediaPreparer?>? _nextTransmuxReady;
  String? _nextTransmuxSession;
  String? _activeTransmuxSession;
  String? _failedNextTransmuxSession;
  DateTime _nextTransmuxRetryAt = DateTime(2000);
  int _nextTransmuxGeneration = 0;
  Timer? _orphanedPlaybackCleanup;
  Timer? _positionTicker;
  bool _orphanedPlayback = false;
  bool _scanning = false;
  bool _connecting = false;
  CastPhase _phase = CastPhase.idle;
  Object? _discoveryError;
  Object? _playbackError;
  String? _disconnectDetail;
  String? _mediaEndDetail;
  bool _disposed = false;
  bool _completionNotified = false;
  Duration _lastKnownMediaPosition = Duration.zero;
  Duration _lastKnownMediaDuration = Duration.zero;
  Duration _expectedMediaDuration = Duration.zero;
  Duration _estimatedMediaPosition = Duration.zero;
  Duration _mediaStartPosition = Duration.zero;
  DateTime? _mediaPlayingSince;
  Duration? _pendingSeekPosition;
  DateTime? _pendingSeekDeadline;

  CastSession? get session => _session;
  Stream<void> get mediaCompleted => _mediaCompleted.stream;
  CastDevice? get device => _device;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  Object? get discoveryError => _discoveryError;
  Object? get playbackError => _playbackError;
  CastPhase get phase => _phase;
  bool get isCasting => _session != null;
  Duration get position {
    final sessionPosition = _session?.position ?? Duration.zero;
    final estimated = _mediaPlayingSince == null
        ? _estimatedMediaPosition
        : _estimatedMediaPosition +
              DateTime.now().difference(_mediaPlayingSince!);
    if (_receiverPositionIsStale(sessionPosition)) return estimated;
    return _maxPosition(sessionPosition, _lastKnownMediaPosition, estimated);
  }

  Duration get duration => _maxDuration(
    _maxDuration(_session?.duration ?? Duration.zero, _lastKnownMediaDuration),
    _expectedMediaDuration,
  );
  bool get isPlaying =>
      _phase == CastPhase.playing || _phase == CastPhase.buffering;
  bool get isBuffering => _phase == CastPhase.buffering;
  bool isTransmuxPreparedFor(String session) =>
      _nextTransmuxSession == session || _activeTransmuxSession == session;

  Future<void> prepareNext(PlaybackPlan plan) async {
    if (_disposed ||
        _connecting ||
        plan.decryptionKey.isEmpty ||
        plan.session == _activeTransmuxSession ||
        plan.session == _nextTransmuxSession ||
        (plan.session == _failedNextTransmuxSession &&
            DateTime.now().isBefore(_nextTransmuxRetryAt))) {
      return;
    }
    final nextGeneration = ++_nextTransmuxGeneration;
    _nextTransmuxSession = plan.session;
    await _discardNextTransmuxer(invalidate: false);
    if (_disposed || nextGeneration != _nextTransmuxGeneration) return;
    final ready =
        CastMediaPreparer.start(
          plan: plan,
          position: Duration.zero,
          waitForCompletion: true,
        ).then<CastMediaPreparer?>((prepared) {
          if (_disposed || nextGeneration != _nextTransmuxGeneration) {
            unawaited(prepared.dispose());
            return null;
          }
          _nextTransmuxer = prepared;
          return prepared;
        }, onError: (Object _) => null);
    _nextTransmuxReady = ready;
    final prepared = await ready;
    if (nextGeneration == _nextTransmuxGeneration && prepared == null) {
      _failedNextTransmuxSession = plan.session;
      _nextTransmuxRetryAt = DateTime.now().add(const Duration(seconds: 30));
      _nextTransmuxSession = null;
      _nextTransmuxReady = null;
    } else if (prepared != null) {
      _failedNextTransmuxSession = null;
      _nextTransmuxRetryAt = DateTime(2000);
    }
  }

  Future<void> _discardNextTransmuxer({bool invalidate = true}) async {
    if (invalidate) {
      _nextTransmuxGeneration++;
      _nextTransmuxSession = null;
    }
    final pending = _nextTransmuxReady;
    _nextTransmuxReady = null;
    final prepared = _nextTransmuxer;
    _nextTransmuxer = null;
    if (pending != null) {
      unawaited(
        pending.then((worker) async {
          if (worker != null && !identical(worker, prepared)) {
            await worker.dispose();
          }
        }),
      );
    }
    await prepared?.dispose();
  }

  CastService get _castService => _service ??= CastService(
    discoveryProviders: [
      DlnaDiscoveryProvider(),
      ChromecastDiscoveryProvider(),
    ],
    sessionFactory: (device) => switch (device.protocol) {
      CastProtocol.chromecast =>
        Platform.isAndroid
            ? NativeChromecastSession(device: device)
            : ChromecastSession(device: device),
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

  Future<void> _setWifiLock(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _deviceChannel.invokeMethod<void>('castWifiLock', {
        'enabled': enabled,
      });
    } on PlatformException catch (error) {
      if (enabled) {
        throw StateError('無法保持 Wi-Fi 休眠連線：${error.message ?? error.code}');
      }
    }
  }

  Future<void> _setCpuLock(bool enabled) async {
    if (!Platform.isAndroid) return;
    try {
      await _deviceChannel.invokeMethod<void>('castCpuLock', {
        'enabled': enabled,
      });
    } on PlatformException {
      return;
    }
  }

  Future<void> _restartDiscovery() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (_disposed || _session != null || _scanning) return;
    unawaited(discover());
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
    _disconnectDetail = null;
    _mediaEndDetail = null;
    final existingSession = _session;
    final continuingSession =
        existingSession != null &&
        _device?.id == device.id &&
        existingSession.state != SessionState.disconnected;
    _lastKnownMediaPosition = Duration.zero;
    _lastKnownMediaDuration = Duration.zero;
    _mediaStartPosition = plan.decryptionKey.isNotEmpty
        ? Duration.zero
        : position;
    _estimatedMediaPosition = _mediaStartPosition;
    _mediaPlayingSince = null;
    _pendingSeekPosition = null;
    _pendingSeekDeadline = null;
    final mediaDuration = plan.duration > Duration.zero
        ? plan.duration
        : duration;
    _expectedMediaDuration =
        plan.decryptionKey.isNotEmpty && mediaDuration > position
        ? mediaDuration - position
        : mediaDuration;
    notifyListeners();
    CastMediaPreparer? prepared;
    CastSession? connectingSession;
    try {
      await BackgroundDownloads.setCastActive(true, deviceName: device.name);
      await _setCpuLock(true);
      final session = continuingSession
          ? existingSession
          : await _castService.connect(device);
      connectingSession = session;
      _session = session;
      _device = device;
      _phase = CastPhase.loading;
      session.updatePosition(_mediaStartPosition);
      session.updateDuration(Duration.zero);
      _startPositionTicker(session);
      await _setWifiLock(true);
      await _sessionUpdates?.cancel();
      _sessionUpdates = session.stateStream.listen((state) {
        if (!identical(_session, session)) return;
        switch (state) {
          case SessionState.connecting:
          case SessionState.connected:
            _phase = CastPhase.connecting;
          case SessionState.reconnecting:
            _phase = CastPhase.connecting;
          case SessionState.loading:
            _completionNotified = false;
            _lastKnownMediaPosition = Duration.zero;
            _lastKnownMediaDuration = Duration.zero;
            _estimatedMediaPosition = _mediaStartPosition;
            _mediaPlayingSince = null;
            _phase = CastPhase.loading;
          case SessionState.playing:
            _completionNotified = false;
            _updateEstimatedMediaPosition(session, playing: true);
            _phase = CastPhase.playing;
            _playbackError = null;
            _mediaEndDetail = null;
          case SessionState.paused:
            _updateEstimatedMediaPosition(session, playing: false);
            _phase = CastPhase.paused;
          case SessionState.buffering:
            _updateEstimatedMediaPosition(session, playing: false);
            _phase = CastPhase.buffering;
          case SessionState.idle:
            _updateEstimatedMediaPosition(session, playing: false);
            if (_isNaturalCompletion(session)) {
              _phase = CastPhase.idle;
              _playbackError = null;
              if (!_completionNotified) {
                _completionNotified = true;
                _mediaCompleted.add(null);
              }
              notifyListeners();
              return;
            }
            if (_connecting || _phase == CastPhase.loading) {
              _phase = CastPhase.loading;
              notifyListeners();
              return;
            }
            _phase = CastPhase.idle;
            _playbackError = StateError(
              _prematureFinishDetail(session) ??
                  _mediaEndDetail ??
                  (session is NativeChromecastSession
                      ? session.receiverStatusDetail
                      : null) ??
                  '電視端已停止目前影片，投放連線仍有效',
            );
            unawaited(BackgroundDownloads.setCastActive(false));
            unawaited(_setWifiLock(false));
            unawaited(_setCpuLock(false));
            notifyListeners();
            return;
          case SessionState.disconnected:
            _updateEstimatedMediaPosition(session, playing: false);
            final detail = _disconnectDetail;
            _disconnectDetail = null;
            final playbackHadStarted =
                {
                  CastPhase.playing,
                  CastPhase.paused,
                  CastPhase.buffering,
                }.contains(_phase) ||
                session.position > Duration.zero ||
                session.duration > Duration.zero;
            _markSessionUnavailable(
              session,
              detail == null
                  ? '投放連線已中斷，正在重新搜尋電視裝置'
                  : '投放連線已中斷（$detail），正在重新搜尋電視裝置',
              preservePlaybackDelivery: playbackHadStarted,
            );
            return;
        }
        notifyListeners();
      });
      await _positionUpdates?.cancel();
      await _durationUpdates?.cancel();
      _positionUpdates = session.positionStream.listen((_) {
        if (identical(_session, session)) {
          _updateEstimatedMediaPosition(
            session,
            playing: session.state == SessionState.playing,
          );
          _rememberMediaProgress(session);
          notifyListeners();
        }
      });
      _durationUpdates = session.durationStream.listen((_) {
        if (identical(_session, session)) {
          _updateEstimatedMediaPosition(
            session,
            playing: session.state == SessionState.playing,
          );
          _rememberMediaProgress(session);
          notifyListeners();
        }
      });
      notifyListeners();
      final path = Uri.tryParse(plan.url)?.path.toLowerCase() ?? '';
      var mediaUrl = plan.url;
      var mediaType = _mediaType(path);
      var mediaHeaders = plan.headers;
      var startPosition = position;
      final mediaDuration = plan.duration > Duration.zero
          ? plan.duration
          : duration;
      var knownDuration = mediaDuration > Duration.zero ? mediaDuration : null;
      if (plan.decryptionKey.isNotEmpty) {
        if (_nextTransmuxSession == plan.session) {
          final pending = _nextTransmuxReady;
          prepared = pending == null ? _nextTransmuxer : await pending;
          _nextTransmuxer = null;
          _nextTransmuxSession = null;
          _nextTransmuxReady = null;
        }
        prepared ??= await CastMediaPreparer.start(
          plan: plan,
          position: position,
        );
        mediaUrl = prepared.playlistUrl;
        mediaType = CastMediaType.hls;
        mediaHeaders = const {};
        startPosition = Duration.zero;
        knownDuration = mediaDuration > position
            ? mediaDuration - position
            : null;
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
      try {
        await session.loadMedia(media);
        if (!identical(_session, session) ||
            session.state == SessionState.disconnected) {
          throw StateError('投放裝置未建立有效的播放工作階段');
        }
        await _waitForPlayableState(session);
      } catch (initialError) {
        if (device.protocol != CastProtocol.chromecast ||
            mediaType != CastMediaType.hls ||
            session.state == SessionState.disconnected) {
          rethrow;
        }
        await prepared?.dispose();
        prepared = await CastMediaPreparer.start(
          plan: plan,
          position: position,
          forceCompatibleCodecs: true,
        );
        final compatibleMedia = CastMedia(
          url: prepared!.playlistUrl,
          type: CastMediaType.hls,
          title: title,
          startPosition: Duration.zero,
          duration: knownDuration,
        );
        try {
          await session.loadMedia(compatibleMedia);
          await _waitForPlayableState(session);
        } catch (fallbackError) {
          throw StateError(
            'Chromecast 原始 HLS 載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）',
          );
        }
      }
      _orphanedPlaybackCleanup?.cancel();
      _orphanedPlaybackCleanup = null;
      _orphanedPlayback = false;
      await _transmuxer?.dispose();
      _transmuxer = prepared;
      _activeTransmuxSession = plan.decryptionKey.isEmpty ? null : plan.session;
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
      if (!_orphanedPlayback) {
        await BackgroundDownloads.setCastActive(false);
        await _setWifiLock(false);
        await _setCpuLock(false);
      }
      await prepared?.dispose();
      await _sessionUpdates?.cancel();
      _sessionUpdates = null;
      await _positionUpdates?.cancel();
      _positionUpdates = null;
      await _durationUpdates?.cancel();
      _durationUpdates = null;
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

  void _startPositionTicker(CastSession session) {
    _positionTicker?.cancel();
    _positionTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!identical(_session, session)) {
        _positionTicker?.cancel();
        _positionTicker = null;
        return;
      }
      if (_phase == CastPhase.playing) {
        _updateEstimatedMediaPosition(session, playing: true);
        _rememberMediaProgress(session);
        notifyListeners();
      }
    });
  }

  bool _isNaturalCompletion(CastSession session) {
    final finished =
        (session is NativeChromecastSession &&
            session.receiverIdleReason?.toUpperCase() == 'FINISHED') ||
        (_mediaEndDetail?.toUpperCase().contains('FINISHED') ?? false);
    if (!finished) return false;
    _updateEstimatedMediaPosition(session, playing: false);
    _rememberMediaProgress(session);
    final duration = _completionDuration(session);
    final position = _maxPosition(
      session.position,
      _lastKnownMediaPosition,
      _estimatedMediaPosition,
    );
    if (duration <= Duration.zero) {
      return position >= const Duration(seconds: 60);
    }
    return position >= duration - _completionTolerance(duration);
  }

  Duration _maxPosition(Duration first, Duration second, Duration third) {
    var result = first;
    if (second > result) result = second;
    if (third > result) result = third;
    return result;
  }

  Duration _maxDuration(Duration first, Duration second) {
    var result = first;
    if (second > result) result = second;
    return result;
  }

  Duration _completionDuration(CastSession session) {
    final reported = _maxDuration(session.duration, _lastKnownMediaDuration);
    return reported > Duration.zero ? reported : _expectedMediaDuration;
  }

  Duration _completionTolerance(Duration duration) => Duration(
    milliseconds: (duration.inMilliseconds * 0.01)
        .round()
        .clamp(2000, 4000)
        .toInt(),
  );

  void _rememberMediaProgress(CastSession session) {
    if (_receiverPositionIsStale(session.position)) return;
    if (session.position > _lastKnownMediaPosition) {
      _lastKnownMediaPosition = session.position;
    }
    if (session.duration > _lastKnownMediaDuration) {
      _lastKnownMediaDuration = session.duration;
    }
  }

  void _updateEstimatedMediaPosition(
    CastSession session, {
    required bool playing,
  }) {
    final now = DateTime.now();
    final started = _mediaPlayingSince;
    var estimated = _estimatedMediaPosition;
    if (started != null) estimated += now.difference(started);
    if (!_receiverPositionIsStale(session.position) &&
        session.position > estimated) {
      estimated = session.position;
    }
    _estimatedMediaPosition = estimated;
    _mediaPlayingSince = playing ? now : null;
  }

  bool _receiverPositionIsStale(Duration position) {
    final target = _pendingSeekPosition;
    final deadline = _pendingSeekDeadline;
    if (target == null || deadline == null) return false;
    if (DateTime.now().isAfter(deadline)) {
      _pendingSeekPosition = null;
      _pendingSeekDeadline = null;
      return false;
    }
    if ((position - target).abs() <= const Duration(seconds: 2)) {
      _pendingSeekPosition = null;
      _pendingSeekDeadline = null;
      return false;
    }
    return true;
  }

  String? _prematureFinishDetail(CastSession session) {
    final finished =
        (session is NativeChromecastSession &&
            session.receiverIdleReason?.toUpperCase() == 'FINISHED') ||
        (_mediaEndDetail?.toUpperCase().contains('FINISHED') ?? false);
    if (!finished) return null;
    _updateEstimatedMediaPosition(session, playing: false);
    _rememberMediaProgress(session);
    final duration = _completionDuration(session);
    final position = _maxPosition(
      session.position,
      _lastKnownMediaPosition,
      _estimatedMediaPosition,
    );
    if (duration <= Duration.zero ||
        position >= duration - _completionTolerance(duration)) {
      return null;
    }
    return '電視端提早結束影片（${position.inMinutes} 分 ${position.inSeconds % 60} 秒／${duration.inMinutes} 分 ${duration.inSeconds % 60} 秒），已停止自動切換下一集';
  }

  CastMediaType _mediaType(String path) {
    if (path.endsWith('.mp4') || path.endsWith('.m4v')) {
      return CastMediaType.mp4;
    }
    if (path.endsWith('.mkv')) return CastMediaType.mkv;
    if (path.endsWith('.ts')) return CastMediaType.mpegTs;
    return CastMediaType.hls;
  }

  Future<void> _waitForPlayableState(CastSession session) async {
    bool playable(SessionState state) => {
      SessionState.playing,
      SessionState.paused,
      SessionState.buffering,
    }.contains(state);
    var state = session.state;
    if (state == SessionState.idle) {
      final detail = session is NativeChromecastSession
          ? session.receiverStatusDetail
          : null;
      throw StateError(detail ?? '電視接收器拒絕載入影片');
    }
    if (!playable(state)) {
      state = await session.stateStream
          .firstWhere(
            (next) =>
                playable(next) ||
                next == SessionState.disconnected ||
                next == SessionState.idle,
          )
          .timeout(
            const Duration(seconds: 15),
            onTimeout: () => throw TimeoutException('電視在 15 秒內未進入可播放狀態'),
          );
    }
    if (!identical(_session, session) ||
        session.state == SessionState.disconnected ||
        !playable(state)) {
      if (session.state == SessionState.idle) {
        final detail = session is NativeChromecastSession
            ? session.receiverStatusDetail
            : null;
        throw StateError(detail ?? '電視接收器拒絕載入影片');
      }
      throw StateError('電視未進入可播放狀態');
    }
  }

  void _markSessionUnavailable(
    CastSession session,
    String reason, {
    bool preservePlaybackDelivery = false,
  }) {
    if (!identical(_session, session)) return;
    _positionTicker?.cancel();
    _positionTicker = null;
    _phase = CastPhase.idle;
    _session = null;
    _device = null;
    _playbackError = StateError(reason);
    final stateUpdates = _sessionUpdates;
    _sessionUpdates = null;
    unawaited(stateUpdates?.cancel());
    final positionUpdates = _positionUpdates;
    _positionUpdates = null;
    unawaited(positionUpdates?.cancel());
    final durationUpdates = _durationUpdates;
    _durationUpdates = null;
    unawaited(durationUpdates?.cancel());
    if (preservePlaybackDelivery &&
        session.device.protocol == CastProtocol.chromecast) {
      unawaited(_discardNextTransmuxer());
      _orphanedPlayback = true;
      _scheduleOrphanedPlaybackCleanup(session);
    } else {
      unawaited(_discardNextTransmuxer());
      _orphanedPlayback = false;
      _orphanedPlaybackCleanup?.cancel();
      _orphanedPlaybackCleanup = null;
      final transmuxer = _transmuxer;
      _transmuxer = null;
      unawaited(transmuxer?.dispose());
      unawaited(BackgroundDownloads.setCastActive(false));
      unawaited(_setWifiLock(false));
      unawaited(_setCpuLock(false));
    }
    notifyListeners();
    unawaited(_restartDiscovery());
  }

  void _scheduleOrphanedPlaybackCleanup(CastSession session) {
    _orphanedPlaybackCleanup?.cancel();
    final remaining = session.duration > session.position
        ? session.duration - session.position
        : Duration.zero;
    final delay = remaining > Duration.zero
        ? remaining + const Duration(minutes: 2)
        : const Duration(minutes: 30);
    _orphanedPlaybackCleanup = Timer(delay, () {
      if (_session != null || !_orphanedPlayback) return;
      if (_connecting) {
        _scheduleOrphanedPlaybackCleanup(session);
        return;
      }
      _orphanedPlayback = false;
      _orphanedPlaybackCleanup = null;
      final transmuxer = _transmuxer;
      _transmuxer = null;
      unawaited(transmuxer?.dispose());
      unawaited(session.disconnect());
      unawaited(BackgroundDownloads.setCastActive(false));
      unawaited(_setWifiLock(false));
      unawaited(_setCpuLock(false));
    });
  }

  Future<CastSession> _activePlaybackSession() async {
    final active = _session;
    if (active == null) {
      throw StateError('投放裝置尚未載入有效影片，請等待影片載入完成');
    }
    bool ready(SessionState state) => {
      SessionState.playing,
      SessionState.paused,
      SessionState.buffering,
    }.contains(state);
    if (ready(active.state)) return active;
    if (active.state == SessionState.disconnected) {
      _markSessionUnavailable(
        active,
        '電視端已結束播放工作階段',
        preservePlaybackDelivery: true,
      );
      throw StateError('電視端已結束播放，正在重新搜尋裝置');
    }
    if (active.state == SessionState.idle) {
      final detail =
          _mediaEndDetail ??
          (active is NativeChromecastSession
              ? active.receiverStatusDetail
              : null) ??
          '電視端目前沒有播放影片';
      _phase = CastPhase.idle;
      _playbackError = StateError(detail);
      notifyListeners();
      throw StateError('$detail，投放連線仍有效');
    }
    try {
      final state = await active.stateStream
          .firstWhere(
            (state) =>
                ready(state) ||
                state == SessionState.idle ||
                state == SessionState.disconnected,
          )
          .timeout(const Duration(seconds: 8));
      if (ready(state) && identical(_session, active)) return active;
      _markSessionUnavailable(active, '電視端未能載入影片');
    } on TimeoutException {
      if (identical(_session, active)) {
        _markSessionUnavailable(active, '電視端載入影片逾時');
      }
    }
    throw StateError('電視端未能載入影片，正在重新搜尋裝置');
  }

  Future<void> play() async {
    await (await _activePlaybackSession()).play();
  }

  Future<void> pause() async {
    await (await _activePlaybackSession()).pause();
  }

  Future<void> seek(Duration position) async {
    final active = await _activePlaybackSession();
    final duration = active.duration;
    final bounded = duration > Duration.zero && position > duration
        ? duration
        : position < Duration.zero
        ? Duration.zero
        : position;
    _pendingSeekPosition = bounded;
    _pendingSeekDeadline = DateTime.now().add(const Duration(seconds: 5));
    _lastKnownMediaPosition = bounded;
    _estimatedMediaPosition = bounded;
    _mediaStartPosition = bounded;
    _mediaPlayingSince = active.state == SessionState.playing
        ? DateTime.now()
        : null;
    notifyListeners();
    try {
      await active.seek(bounded);
    } catch (_) {
      _pendingSeekPosition = null;
      _pendingSeekDeadline = null;
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setVolume(double volume) async {
    final active = await _activePlaybackSession();
    await active.setVolume(volume.clamp(0.0, 1.0).toDouble());
  }

  Future<void> stop() async {
    _positionTicker?.cancel();
    _positionTicker = null;
    _orphanedPlaybackCleanup?.cancel();
    _orphanedPlaybackCleanup = null;
    _orphanedPlayback = false;
    _pendingSeekPosition = null;
    _pendingSeekDeadline = null;
    final active = _session ?? _castService.activeSession;
    await _sessionUpdates?.cancel();
    _sessionUpdates = null;
    await _positionUpdates?.cancel();
    _positionUpdates = null;
    await _durationUpdates?.cancel();
    _durationUpdates = null;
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
      await BackgroundDownloads.setCastActive(false);
      await _setWifiLock(false);
      await _setCpuLock(false);
      await _transmuxer?.dispose();
      _transmuxer = null;
      _activeTransmuxSession = null;
      await _discardNextTransmuxer();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _positionTicker?.cancel();
    _positionTicker = null;
    _orphanedPlaybackCleanup?.cancel();
    _orphanedPlaybackCleanup = null;
    _orphanedPlayback = false;
    _castService.stopDiscovery();
    unawaited(_discovery?.cancel());
    unawaited(_sessionUpdates?.cancel());
    unawaited(_positionUpdates?.cancel());
    unawaited(_durationUpdates?.cancel());
    unawaited(_releaseMulticastLock());
    unawaited(BackgroundDownloads.setCastActive(false));
    unawaited(_setWifiLock(false));
    unawaited(_setCpuLock(false));
    unawaited(_service?.dispose());
    unawaited(_transmuxer?.dispose());
    _transmuxer = null;
    _activeTransmuxSession = null;
    unawaited(_discardNextTransmuxer());
    _service = null;
    unawaited(_mediaCompleted.close());
    _session = null;
    _device = null;
    _phase = CastPhase.idle;
    super.dispose();
  }
}
