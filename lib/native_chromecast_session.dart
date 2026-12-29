import 'dart:async';
import 'dart:io';

import 'cast_media_preparer.dart';

import 'package:dart_cast/dart_cast.dart';
import 'package:flutter/services.dart';

abstract interface class CastSessionDiagnostics {
  String? get receiverStatusDetail;
  String? get receiverIdleReason;
}

class NativeChromecastSession extends CastSession
    implements CastSessionDiagnostics {
  NativeChromecastSession({required CastDevice device}) : super(device);

  static const _methods = MethodChannel('duanju/native_cast');
  static const _events = EventChannel('duanju/native_cast_events');

  final TsHlsMediaTransformer _transformer = const TsHlsMediaTransformer(
    wrapRemoteTs: true,
  );
  final Map<String, int> _trackIds = {};
  MediaProxy? _proxy;
  StreamSubscription<dynamic>? _eventSubscription;
  bool _connecting = false;
  bool _disconnecting = false;
  bool _proxyStarted = false;
  HttpServer? _subtitleServer;
  String? _receiverStatusDetail;
  String? _receiverIdleReason;

  @override
  String? get receiverStatusDetail => _receiverStatusDetail;
  @override
  String? get receiverIdleReason => _receiverIdleReason;

  @override
  Future<void> connect() async {
    _connecting = true;
    _disconnecting = false;
    stateMachine.transitionTo(SessionState.connecting);
    _eventSubscription = _events.receiveBroadcastStream().listen(
      _handleEvent,
      onError: (Object error) {
        if (!_disconnecting && state != SessionState.disconnected) {
          _transition(SessionState.reconnecting);
        }
      },
    );
    try {
      await _methods.invokeMethod<void>('connect', {
        'host': device.address.address,
      });
      _transition(SessionState.connected);
    } catch (_) {
      _disconnecting = true;
      await _eventSubscription?.cancel();
      _eventSubscription = null;
      _transition(SessionState.disconnected);
      rethrow;
    } finally {
      _connecting = false;
    }
  }

  @override
  Future<void> loadMedia(CastMedia media) async {
    if (state == SessionState.disconnected) {
      throw StateError('Google Cast 工作階段尚未連線');
    }
    _receiverStatusDetail = null;
    _receiverIdleReason = null;
    updatePosition(media.startPosition ?? Duration.zero);
    updateDuration(Duration.zero);
    _transition(SessionState.loading);
    final proxy = _proxy ??= MediaProxy();
    if (!_proxyStarted) {
      await proxy.start(targetDeviceIp: device.address.address);
      _proxyStarted = true;
    }
    final transformed =
        media.type == CastMediaType.hls &&
            !media.isLocalFile &&
            media.source == null
        ? TransformedMedia(
            proxyUrl: proxy.registerMedia(
              media.url,
              headers: media.httpHeaders,
              stripDvbTables: false,
            ),
            effectiveType: CastMediaType.hls,
          )
        : await _transformer.transform(media, proxy);
    _trackIds.clear();
    final tracks = <Map<String, Object>>[];
    for (var index = 0; index < media.subtitles.length; index++) {
      final subtitle = media.subtitles[index];
      final id = index + 1;
      _trackIds[subtitle.url] = id;
      var subtitleUrl = subtitle.url;
      if (subtitle.format != 'vtt' &&
          !subtitleUrl.startsWith('http://127.0.0.1:')) {
        final directory = await Directory.systemTemp.createTemp(
          'cast_subtitle_',
        );
        final convertedPath = await CastMediaPreparer.convertSubtitleToWebvtt(
          subtitleUrl,
          directoryPath: directory.path,
          position: media.startPosition ?? Duration.zero,
          headers: media.httpHeaders,
        );
        final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        await _subtitleServer?.close(force: true);
        _subtitleServer = server;
        server.listen((request) async {
          if (request.uri.path == '/selected.vtt') {
            request.response.headers.contentType = ContentType(
              'text',
              'vtt',
              charset: 'utf-8',
            );
            final bytes = await File(convertedPath).readAsBytes();
            request.response.add(bytes);
          } else {
            request.response.statusCode = HttpStatus.notFound;
          }
          await request.response.close();
        });
        subtitleUrl = 'http://127.0.0.1:${server.port}/selected.vtt';
      }
      String registeredSubtitleUrl = subtitleUrl;
      try {
        registeredSubtitleUrl = proxy.registerSubtitle(
          subtitleUrl,
          headers: media.httpHeaders,
        );
      } catch (error) {
        CastLogger.warning('Chromecast 字幕代理註冊失敗，改用原始字幕 URL：$error');
      }
      tracks.add({
        'id': id,
        'url': registeredSubtitleUrl,
        'label': subtitle.label,
        'language': subtitle.language,
      });
    }
    final activeTrackId = media.defaultSubtitle == null
        ? null
        : _trackIds[media.defaultSubtitle!.url];
    await _methods.invokeMethod<void>('loadMedia', {
      'url': transformed.proxyUrl,
      'contentType': _contentType(transformed.effectiveType),
      'title': media.title,
      'durationMs': media.duration?.inMilliseconds,
      'startPositionMs': media.startPosition?.inMilliseconds,
      'tracks': tracks,
      'activeTrackId': activeTrackId,
      'isLive': media.duration == null,
      'playbackRate': 1.0,
    });
  }

  @override
  Future<void> play() => _methods.invokeMethod<void>('play');

  @override
  Future<void> pause() => _methods.invokeMethod<void>('pause');

  @override
  Future<void> stop() => _methods.invokeMethod<void>('stopMedia');

  @override
  Future<void> seek(Duration position) => _methods.invokeMethod<void>('seek', {
    'positionMs': position.inMilliseconds,
  });

  @override
  Future<void> setVolume(double volume) => _methods.invokeMethod<void>(
    'setVolume',
    {'volume': volume.clamp(0, 1).toDouble()},
  );

  @override
  Future<void> setSubtitle(CastSubtitle? subtitle) =>
      _methods.invokeMethod<void>('setSubtitle', {
        'trackId': subtitle == null ? null : _trackIds[subtitle.url],
      });

  @override
  Future<void> disconnect() async {
    _disconnecting = true;
    try {
      await _methods.invokeMethod<void>('disconnect');
    } finally {
      await _eventSubscription?.cancel();
      _eventSubscription = null;
      await _proxy?.stop();
      _proxy = null;
      _proxyStarted = false;
      await _subtitleServer?.close(force: true);
      _subtitleServer = null;
      _transition(SessionState.disconnected);
    }
  }

  @override
  void dispose() {
    _disconnecting = true;
    unawaited(_eventSubscription?.cancel());
    unawaited(_proxy?.stop());
    _proxyStarted = false;
    unawaited(_subtitleServer?.close(force: true));
    super.dispose();
  }

  void _handleEvent(dynamic value) {
    if (value is! Map || _disconnecting) return;
    if (value['state'] == 'idle') {
      final reason = value['detail'] as String? ?? '原因未提供';
      _receiverIdleReason = reason;
      final playerStateCode = value['playerStateCode'];
      final idleReasonCode = value['idleReasonCode'];
      final contentType = value['contentType'];
      _receiverStatusDetail = [
        '接收器回報 IDLE：$reason',
        if (playerStateCode is num || idleReasonCode is num)
          '狀態碼 ${playerStateCode ?? "?"}／停止原因碼 ${idleReasonCode ?? "?"}',
        if (contentType is String && contentType.isNotEmpty) '格式 $contentType',
      ].join('；');
    } else if (value['state'] == 'loading' ||
        value['state'] == 'playing' ||
        value['state'] == 'buffering') {
      _receiverStatusDetail = null;
      _receiverIdleReason = null;
    }
    final next = switch (value['state']) {
      'connecting' => SessionState.connecting,
      'connected' => SessionState.connected,
      'reconnecting' => SessionState.reconnecting,
      'loading' => SessionState.loading,
      'playing' => SessionState.playing,
      'paused' => SessionState.paused,
      'buffering' => SessionState.buffering,
      'idle' => SessionState.idle,
      'disconnected' => SessionState.disconnected,
      _ => null,
    };
    if (value['positionMs'] is num) {
      final position = Duration(
        milliseconds: (value['positionMs'] as num).round(),
      );
      if (position > Duration.zero || value['state'] != 'idle') {
        updatePosition(position);
      }
    }
    if (value['durationMs'] is num) {
      final duration = Duration(
        milliseconds: (value['durationMs'] as num).round(),
      );
      if (duration > Duration.zero) updateDuration(duration);
    }
    if (value['volume'] is num) {
      updateVolume((value['volume'] as num).toDouble().clamp(0.0, 1.0));
    }
    if (next != null && !(next == SessionState.disconnected && _connecting)) {
      _transition(next);
    }
  }

  void _transition(SessionState next) {
    if (state == next ||
        state == SessionState.disconnected && next != SessionState.connecting) {
      return;
    }
    if (stateMachine.canTransitionTo(next)) {
      stateMachine.transitionTo(next);
    }
  }

  String _contentType(CastMediaType type) => switch (type) {
    CastMediaType.hls => 'application/x-mpegURL',
    CastMediaType.mp4 => 'video/mp4',
    CastMediaType.mkv => 'video/x-matroska',
    CastMediaType.mpegTs => 'video/mp2t',
  };
}
