import 'dart:async';
import 'dart:io';

import 'package:dart_cast/dart_cast.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';

class CastController extends ChangeNotifier {
  CastController._();

  static final CastController current = CastController._();
  static const _deviceChannel = MethodChannel('duanju/device');

  CastService? _service;
  CastSession? _session;
  CastDevice? _device;
  StreamSubscription<List<CastDevice>>? _discovery;
  StreamSubscription<SessionState>? _sessionUpdates;
  bool _scanning = false;
  bool _connecting = false;
  Object? _discoveryError;
  bool _disposed = false;

  CastSession? get session => _session;
  CastDevice? get device => _device;
  bool get scanning => _scanning;
  bool get connecting => _connecting;
  Object? get discoveryError => _discoveryError;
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
    _connecting = true;
    notifyListeners();
    try {
      final session = await _castService.connect(device);
      _session = session;
      _device = device;
      final path = Uri.tryParse(plan.url)?.path.toLowerCase() ?? '';
      final mediaType = _mediaType(path);
      final startPosition = position > Duration.zero ? position : null;
      final knownDuration = duration > Duration.zero ? duration : null;
      final uri = Uri.tryParse(plan.url);
      final localFile =
          plan.local &&
          uri != null &&
          uri.scheme != 'http' &&
          uri.scheme != 'https' &&
          uri.scheme != 'content';
      final media = localFile
          ? CastMedia.file(
              filePath: uri!.scheme == 'file' ? uri.toFilePath() : plan.url,
              type: mediaType,
              title: title,
              startPosition: startPosition,
              duration: knownDuration,
            )
          : CastMedia(
              url: plan.url,
              type: mediaType,
              httpHeaders: plan.headers,
              title: title,
              startPosition: startPosition,
              duration: knownDuration,
            );
      await session.loadMedia(media);
      await _sessionUpdates?.cancel();
      _sessionUpdates = session.stateStream.listen((_) => notifyListeners());
    } catch (_) {
      final active = _castService.activeSession;
      if (active != null) {
        try {
          await active.disconnect();
        } catch (_) {
          _service?.stopDiscovery();
        }
      }
      _session = null;
      _device = null;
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

  Future<void> play() async {
    await _session?.play();
  }

  Future<void> pause() async {
    await _session?.pause();
  }

  Future<void> stop() async {
    final active = _session;
    await _sessionUpdates?.cancel();
    _sessionUpdates = null;
    _session = null;
    _device = null;
    notifyListeners();
    if (active != null) {
      await active.stop();
      await active.disconnect();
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
    _service = null;
    _session = null;
    _device = null;
    super.dispose();
  }
}
