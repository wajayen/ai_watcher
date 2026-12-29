import 'cast_tracks.dart';
import 'dart:async';
import 'dart:io';

import 'package:dart_cast/dart_cast.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'cast_media_preparer.dart';
import 'cast_media_timeline.dart';
import 'cast_playback_format.dart';
import 'cast_receiver_diagnostics.dart';
import 'background_downloads.dart';
import 'app_shutdown.dart';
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
  CastController._() : _connectOverride = null {
    CastLogger.setCallback((level, message) {
      final update = CastReceiverDiagnostics.parse(level, message);
      if (update == null) return;
      _mediaEndDetail = update.mediaEndDetail ?? _mediaEndDetail;
      final disconnectDetail = update.disconnectDetail;
      if (disconnectDetail == null) return;
      if (update.keepExistingDisconnectDetail) {
        _disconnectDetail ??= disconnectDetail;
      } else {
        _disconnectDetail = disconnectDetail;
      }
    });
  }

  @visibleForTesting
  CastController.withConnector(this._connectOverride);

  final Future<CastSession> Function(CastDevice)? _connectOverride;
  static final CastController current = CastController._();
  final StreamController<void> _mediaCompleted =
      StreamController<void>.broadcast();
  final _timeline = CastMediaTimeline();
  static const _deviceChannel = MethodChannel('duanju/device');

  CastService? _service;
  CastSession? _session;
  CastDevice? _device;
  StreamSubscription<List<CastDevice>>? _discovery;
  StreamSubscription<SessionState>? _sessionUpdates;
  bool _reconnectAttempted = false;
  StreamSubscription<Duration>? _positionUpdates;
  StreamSubscription<Duration>? _durationUpdates;
  CastMediaPreparer? _transmuxer;
  CastMediaPreparer? _nextTransmuxer;
  Future<CastMediaPreparer?>? _nextTransmuxReady;
  String? _nextTransmuxSession;
  String? _activeTransmuxSession;
  String? _failedNextTransmuxSession;
  DateTime _nextTransmuxRetryAt = DateTime(2000);
  int _transmuxFailures = 0;
  String? _transmuxRetryNotice;
  int _nextTransmuxGeneration = 0;
  Timer? _orphanedPlaybackCleanup;
  Timer? _positionTicker;
  bool _orphanedPlayback = false;
  bool _scanning = false;
  bool _connecting = false;
  int _castGeneration = 0;
  Future<void>? _stopping;
  CastPhase _phase = CastPhase.idle;
  Object? _discoveryError;
  Object? _playbackError;
  String? _disconnectDetail;
  String? _mediaEndDetail;
  bool _disposed = false;
  bool _completionNotified = false;
  double _playbackRate = 1.0;

  CastSession? get session => _session;
  Stream<void> get mediaCompleted => _mediaCompleted.stream;
  CastDevice? get device => _device;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  Object? get discoveryError => _discoveryError;
  Object? get playbackError => _playbackError;
  CastPhase get phase => _phase;
  bool get isCasting => _session != null;
  String get diagnosticSnapshot => [
    'device=${_device?.name ?? "-"}',
    'protocol=${_device?.protocol.name ?? "-"}',
    'phase=${_phase.name}',
    'session=${_session?.state.name ?? "-"}',
    'positionMs=${position.inMilliseconds}',
    'durationMs=${duration.inMilliseconds}',
    'audioClockMs=${_timeline.audioClockOffset.inMilliseconds}',
    if (_disconnectDetail != null)
      'disconnect=${CastReceiverDiagnostics.redact(_disconnectDetail!)}',
    if (_mediaEndDetail != null)
      'mediaEnd=${CastReceiverDiagnostics.redact(_mediaEndDetail!)}',
    if (_playbackError != null)
      'error=${CastReceiverDiagnostics.redact(_playbackError.toString())}',
  ].join('\n');
  Duration get position {
    return _timeline.position(_session?.position ?? Duration.zero);
  }

  Duration get duration =>
      _timeline.duration(_session?.duration ?? Duration.zero);
  bool get isPlaying =>
      _phase == CastPhase.playing || _phase == CastPhase.buffering;
  bool get isBuffering => _phase == CastPhase.buffering;
  double get playbackRate => _playbackRate;

  /// 預轉譯自動重試被暫停時給使用者的提示。
  String? get transmuxRetryNotice => _transmuxRetryNotice;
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
      _transmuxFailures++;
      final backoffSeconds = _transmuxFailures <= 3
          ? 30 * (1 << (_transmuxFailures - 1))
          : 300;
      _nextTransmuxRetryAt = DateTime.now().add(
        Duration(seconds: backoffSeconds),
      );
      if (backoffSeconds >= 300) {
        _transmuxRetryNotice = '下一集預轉譯連續失敗，已延後 5 分鐘再自動重試';
      }
      _nextTransmuxSession = null;
      _nextTransmuxReady = null;
    } else if (prepared != null) {
      _failedNextTransmuxSession = null;
      _transmuxFailures = 0;
      _transmuxRetryNotice = null;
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
    CastTrackSelection tracks = const CastTrackSelection(),
  }) async {
    if (_disposed || _connecting || _stopping != null) {
      throw StateError('投放連線或收尾正在進行');
    }
    final generation = ++_castGeneration;
    bool current() => !_disposed && generation == _castGeneration;
    void checkCurrent() {
      if (!current()) throw StateError('投放已停止');
    }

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
    final mediaDuration = plan.duration > Duration.zero
        ? plan.duration
        : duration;
    _timeline.beginMedia(
      position: position,
      duration: mediaDuration,
      transformed: plan.decryptionKey.isNotEmpty || tracks.requiresPreparation,
    );
    notifyListeners();
    CastMediaPreparer? prepared;
    CastSession? connectingSession;
    try {
      await BackgroundDownloads.setCastActive(true);
      checkCurrent();
      await _setCpuLock(true);
      checkCurrent();
      final session = continuingSession
          ? existingSession
          : await (_connectOverride?.call(device) ??
                _castService.connect(device));
      connectingSession = session;
      checkCurrent();
      _session = session;
      _reconnectAttempted = false;
      _device = device;
      _phase = CastPhase.loading;
      session.updatePosition(_timeline.startPosition);
      session.updateDuration(Duration.zero);
      _startPositionTicker(session);
      await _setWifiLock(true);
      checkCurrent();
      await _sessionUpdates?.cancel();
      checkCurrent();
      var playbackConfirmed = false;
      var notificationHiddenForReconnect = false;
      _sessionUpdates = session.stateStream.listen((state) {
        if (!current() || !identical(_session, session)) return;
        switch (state) {
          case SessionState.connecting:
          case SessionState.connected:
            _phase = CastPhase.connecting;
          case SessionState.reconnecting:
            _phase = CastPhase.connecting;
            notificationHiddenForReconnect = playbackConfirmed;
            unawaited(BackgroundDownloads.hideCastNotification());
            if (Platform.isWindows && !_reconnectAttempted) {
              _reconnectAttempted = true;
              unawaited(session.connect().catchError((Object _) {}));
            }
          case SessionState.loading:
            _completionNotified = false;
            _timeline.beginLoading();
            _phase = CastPhase.loading;
          case SessionState.playing:
            _completionNotified = false;
            _rememberMediaProgress(session, playing: true);
            _phase = CastPhase.playing;
            _playbackError = null;
            _mediaEndDetail = null;
          case SessionState.paused:
            _rememberMediaProgress(session, playing: false);
            _phase = CastPhase.paused;
          case SessionState.buffering:
            _rememberMediaProgress(session, playing: false);
            _phase = CastPhase.buffering;
          case SessionState.idle:
            notificationHiddenForReconnect = false;
            final finish = _assessFinished(session);
            if (finish == CastFinishAssessment.completed) {
              _phase = CastPhase.idle;
              _playbackError = null;
              unawaited(BackgroundDownloads.setCastActive(false));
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
              (finish == CastFinishAssessment.premature
                      ? _timeline.prematureFinishDetail(
                          position: session.position,
                          duration: session.duration,
                        )
                      : null) ??
                  _mediaEndDetail ??
                  _receiverStatusDetail(session) ??
                  '電視端已停止目前影片，投放連線仍有效',
            );
            unawaited(BackgroundDownloads.setCastActive(false));
            unawaited(_setWifiLock(false));
            unawaited(_setCpuLock(false));
            notifyListeners();
            return;
          case SessionState.disconnected:
            _rememberMediaProgress(session, playing: false);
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
        if (notificationHiddenForReconnect &&
            (state == SessionState.playing || state == SessionState.paused)) {
          notificationHiddenForReconnect = false;
          unawaited(
            BackgroundDownloads.setCastActive(
              true,
              deviceName: device.name,
            ).catchError((Object _) {}),
          );
        }
        notifyListeners();
      });
      await _positionUpdates?.cancel();
      checkCurrent();
      await _durationUpdates?.cancel();
      checkCurrent();
      _positionUpdates = session.positionStream.listen((_) {
        if (current() && identical(_session, session)) {
          _rememberMediaProgress(
            session,
            playing: session.state == SessionState.playing,
          );
          notifyListeners();
        }
      });
      _durationUpdates = session.durationStream.listen((_) {
        if (current() && identical(_session, session)) {
          _rememberMediaProgress(
            session,
            playing: session.state == SessionState.playing,
          );
          notifyListeners();
        }
      });
      notifyListeners();
      var mediaUrl = plan.url;
      var mediaType = CastPlaybackFormat.fromPlan(plan);
      var mediaHeaders = plan.headers;
      var startPosition = position;
      final mediaDuration = plan.duration > Duration.zero
          ? plan.duration
          : duration;
      var knownDuration = mediaDuration > Duration.zero ? mediaDuration : null;
      if (plan.decryptionKey.isNotEmpty || tracks.requiresPreparation) {
        if (tracks.requiresPreparation) {
          await _discardNextTransmuxer();
          checkCurrent();
        }
        if (!tracks.requiresPreparation &&
            _nextTransmuxSession == plan.session) {
          final pending = _nextTransmuxReady;
          prepared = pending == null ? _nextTransmuxer : await pending;
          checkCurrent();
          _nextTransmuxer = null;
          _nextTransmuxSession = null;
          _nextTransmuxReady = null;
        }
        prepared ??= await CastMediaPreparer.start(
          plan: plan,
          position: position,
          tracks: tracks,
        );
        checkCurrent();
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
              subtitles: prepared?.selectedSubtitle == null
                  ? const []
                  : [prepared!.selectedSubtitle!],
              defaultSubtitle: prepared?.selectedSubtitle,
            );
      try {
        await session.loadMedia(media);
        checkCurrent();
        if (!identical(_session, session) ||
            session.state == SessionState.disconnected) {
          throw StateError('投放裝置未建立有效的播放工作階段');
        }
        await _waitForPlayableState(session);
      } catch (initialError) {
        checkCurrent();
        var guessedRecovered = false;
        final guessedType = CastPlaybackFormat.fromContentType(plan.mimeType);
        if (guessedType != null && guessedType != mediaType) {
          try {
            await session.loadMedia(
              CastMedia(
                url: mediaUrl,
                type: guessedType,
                httpHeaders: mediaHeaders,
                title: title,
                startPosition: startPosition,
                duration: knownDuration,
                subtitles: prepared?.selectedSubtitle == null
                    ? const []
                    : [prepared!.selectedSubtitle!],
                defaultSubtitle: prepared?.selectedSubtitle,
              ),
            );
            checkCurrent();
            await _waitForPlayableState(session);
            mediaType = guessedType;
            guessedRecovered = true;
          } catch (_) {
            // Content-Type 猜測載入也失敗，繼續走 H.264 轉碼備援
          }
        }
        if (!guessedRecovered &&
            !CastPlaybackFormat.shouldRetryWithH264(
              protocol: device.protocol,
              mediaType: mediaType,
              state: session.state,
            )) {
          rethrow;
        }
        if (!guessedRecovered) {
          await prepared?.dispose();
          prepared = null;
          checkCurrent();
          prepared = await CastMediaPreparer.start(
            plan: plan,
            position: position,
            forceCompatibleCodecs: true,
            tracks: tracks,
          );
          checkCurrent();
          _timeline.beginMedia(
            position: position,
            duration: mediaDuration,
            transformed: true,
          );
          final compatibleMedia = CastMedia(
            url: prepared.playlistUrl,
            type: CastMediaType.hls,
            title: title,
            startPosition: Duration.zero,
            duration: mediaDuration > position
                ? mediaDuration - position
                : knownDuration,
            subtitles: prepared.selectedSubtitle == null
                ? const []
                : [prepared.selectedSubtitle!],
            defaultSubtitle: prepared.selectedSubtitle,
          );
          try {
            await session.loadMedia(compatibleMedia);
            checkCurrent();
            await _waitForPlayableState(session);
          } catch (fallbackError) {
            throw StateError(
              'Chromecast 原始 HLS 載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）',
            );
          }
        }
      }
      checkCurrent();
      if (!identical(_session, session) ||
          session.state == SessionState.disconnected ||
          session.state == SessionState.idle) {
        throw StateError('投放裝置已結束目前影片');
      }
      await BackgroundDownloads.setCastActive(true, deviceName: device.name);
      checkCurrent();
      playbackConfirmed = true;
      _orphanedPlaybackCleanup?.cancel();
      _orphanedPlaybackCleanup = null;
      _orphanedPlayback = false;
      await _transmuxer?.dispose();
      checkCurrent();
      _transmuxer = prepared;
      _activeTransmuxSession = prepared == null ? null : plan.session;
      prepared = null;
    } catch (error) {
      if (!current()) {
        final lateSession = connectingSession;
        if (lateSession != null) {
          await releaseExternalResource('斷開過期投放連線', lateSession.disconnect);
        }
        final lateMedia = prepared;
        if (lateMedia != null) {
          await releaseExternalResource('回收過期投放串流', lateMedia.dispose);
        }
        await releaseExternalResource('回收投放資源', () => stop(closing: true));
        throw StateError('投放已停止');
      }
      _playbackError = error;
      _phase = CastPhase.failed;
      final active = connectingSession ?? _service?.activeSession;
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
      if (!_disposed) notifyListeners();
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
        _rememberMediaProgress(session, playing: true);
        notifyListeners();
      }
    });
  }

  CastFinishAssessment _assessFinished(CastSession session) {
    final finished =
        _receiverIdleReason(session)?.toUpperCase() == 'FINISHED' ||
        (_mediaEndDetail?.toUpperCase().contains('FINISHED') ?? false);
    return _timeline.assessFinished(
      finished: finished,
      position: session.position,
      duration: session.duration,
    );
  }

  String? _receiverStatusDetail(CastSession session) =>
      session is CastSessionDiagnostics
      ? (session as CastSessionDiagnostics).receiverStatusDetail
      : null;

  String? _receiverIdleReason(CastSession session) =>
      session is CastSessionDiagnostics
      ? (session as CastSessionDiagnostics).receiverIdleReason
      : null;

  void _rememberMediaProgress(CastSession session, {required bool playing}) {
    _timeline.observe(
      position: session.position,
      duration: session.duration,
      playing: playing,
    );
  }

  Future<void> _waitForPlayableState(CastSession session) async {
    bool playable(SessionState state) => {
      SessionState.playing,
      SessionState.paused,
      SessionState.buffering,
    }.contains(state);
    var state = session.state;
    if (state == SessionState.idle) {
      final detail = _receiverStatusDetail(session);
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
        final detail = _receiverStatusDetail(session);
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
      unawaited(BackgroundDownloads.hideCastNotification());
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
          _mediaEndDetail ?? _receiverStatusDetail(active) ?? '電視端目前沒有播放影片';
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
    _timeline.seek(bounded, playing: active.state == SessionState.playing);
    notifyListeners();
    try {
      await active.seek(bounded);
    } catch (_) {
      notifyListeners();
      rethrow;
    }
  }

  Future<void> setVolume(double volume) async {
    final active = await _activePlaybackSession();
    await active.setVolume(volume.clamp(0.0, 1.0).toDouble());
  }

  /// 套用倍速到電視端；接收端不支援時由 session 端降級處理。
  Future<void> setPlaybackRate(double rate) async {
    final active = await _activePlaybackSession();
    await active.setPlaybackRate(rate.clamp(0.25, 4.0).toDouble());
    _playbackRate = rate.clamp(0.25, 4.0).toDouble();
    notifyListeners();
  }

  Future<void> stop({bool closing = false}) => _stopping ??= _stop(
    closing: closing,
  ).whenComplete(() => _stopping = null);

  Future<void> _stop({required bool closing}) async {
    _castGeneration++;
    _positionTicker?.cancel();
    _positionTicker = null;
    _orphanedPlaybackCleanup?.cancel();
    _orphanedPlaybackCleanup = null;
    _orphanedPlayback = false;
    _timeline.clearPendingSeek();
    final active = _session ?? _service?.activeSession;
    await _sessionUpdates?.cancel();
    _sessionUpdates = null;
    await _positionUpdates?.cancel();
    _positionUpdates = null;
    await _durationUpdates?.cancel();
    _durationUpdates = null;
    _session = null;
    _device = null;
    _phase = CastPhase.idle;
    if (!_disposed) notifyListeners();
    try {
      if (active != null) {
        if (closing) {
          await releaseExternalResource('停止接收端投放', active.stop);
          await releaseExternalResource('斷開投放裝置', active.disconnect);
        } else {
          try {
            await active.stop();
          } finally {
            await active.disconnect();
          }
        }
      }
    } finally {
      await CleanupBatch().run({
        '停止投放通知': () => BackgroundDownloads.setCastActive(false),
        '釋放投放 Wi-Fi 鎖': () => _setWifiLock(false),
        '釋放投放 CPU 鎖': () => _setCpuLock(false),
        '釋放投放串流': () async {
          await _transmuxer?.dispose();
          _transmuxer = null;
          _activeTransmuxSession = null;
        },
        '釋放下一集投放串流': () => _discardNextTransmuxer(),
      });
    }
  }

  Future<void> reset() async {
    _castGeneration++;
    _scanning = false;
    _discoveryError = null;
    _playbackError = null;
    _disconnectDetail = null;
    _mediaEndDetail = null;
    _service?.stopDiscovery();
    await _discovery?.cancel();
    _discovery = null;
    await _releaseMulticastLock();
    await stop(closing: true);
    final service = _service;
    _service = null;
    await service?.dispose();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _castGeneration++;
    _positionTicker?.cancel();
    _positionTicker = null;
    _orphanedPlaybackCleanup?.cancel();
    _orphanedPlaybackCleanup = null;
    _orphanedPlayback = false;
    _service?.stopDiscovery();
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
