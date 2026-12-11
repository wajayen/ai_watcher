class CastReceiverDiagnosticUpdate {
  const CastReceiverDiagnosticUpdate({
    this.mediaEndDetail,
    this.disconnectDetail,
    this.keepExistingDisconnectDetail = false,
  });

  final String? mediaEndDetail;
  final String? disconnectDetail;
  final bool keepExistingDisconnectDetail;
}

class CastReceiverDiagnostics {
  static const _mediaStatusPrefix =
      'Chromecast: RX ns=urn:x-cast:com.google.cast.media type=MEDIA_STATUS';

  static CastReceiverDiagnosticUpdate? parse(String level, String message) {
    String? mediaEndDetail;
    String? disconnectDetail;
    var keepExistingDisconnectDetail = false;

    if (message.startsWith(_mediaStatusPrefix)) {
      final playerState = RegExp(
        r'playerState:\s*([A-Z_]+)',
      ).firstMatch(message)?.group(1);
      if (playerState == 'IDLE') {
        final idleReason = RegExp(
          r'idleReason:\s*([A-Z_]+)',
        ).firstMatch(message)?.group(1);
        mediaEndDetail = idleReason == null
            ? '接收器回報 IDLE，未提供停止原因'
            : '接收器回報 IDLE：$idleReason';
      }
    }

    if (level == 'WARNING' || level == 'ERROR') {
      if (message.startsWith('Chromecast: receiver app closed (')) {
        disconnectDetail = message
            .substring('Chromecast: receiver app closed ('.length)
            .replaceFirst(RegExp(r'\)$'), '');
      } else if (message.startsWith(
        'Chromecast: no message from the device for ',
      )) {
        final seconds = RegExp(r'for (\d+s)').firstMatch(message)?.group(1);
        disconnectDetail = seconds == null
            ? 'Chromecast 心跳逾時，接收器沒有回覆'
            : 'Chromecast 心跳逾時（$seconds 沒有接收器回覆）';
      } else if (message.startsWith('Chromecast: socket lost')) {
        disconnectDetail = 'Chromecast 控制 socket 已關閉';
        keepExistingDisconnectDetail = true;
      } else if (message.startsWith('Chromecast: message stream error:')) {
        disconnectDetail = message.replaceFirst(
          'Chromecast: message stream error: ',
          'Chromecast 訊息串流錯誤：',
        );
      } else if (message.startsWith(
        'Chromecast: message stream closed unexpectedly',
      )) {
        disconnectDetail = 'Chromecast 訊息串流意外結束';
        keepExistingDisconnectDetail = true;
      }
    }

    if (mediaEndDetail == null && disconnectDetail == null) return null;
    return CastReceiverDiagnosticUpdate(
      mediaEndDetail: mediaEndDetail,
      disconnectDetail: disconnectDetail,
      keepExistingDisconnectDetail: keepExistingDisconnectDetail,
    );
  }

  static String redact(String message) {
    final urlPattern = RegExp(r'https?://\S+');
    final withoutUrls = message.replaceAllMapped(urlPattern, (match) {
      final uri = Uri.tryParse(match.group(0)!);
      if (uri == null) return '[URL]';
      final segments = uri.pathSegments
          .map((segment) => segment.length >= 24 ? '[redacted]' : segment)
          .toList();
      return Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        pathSegments: segments,
      ).toString();
    });
    return withoutUrls.replaceAllMapped(
      RegExp(
        r'\b(token|cookie|authorization|signature|sign|key)=([^\s&]+)',
        caseSensitive: false,
      ),
      (match) => '${match.group(1)}=[redacted]',
    );
  }
}
