part of 'lan_controller.dart';

class _LanDownloadShare {
  _LanDownloadShare(this.file, this.plan, this.remote, this.host, this.source);
  final File file;
  final PlaybackPlan plan;
  final LanConnection remote;
  final String host, source;
  int transfers = 0;
  bool closing = false;
  bool released = false;
  Future<void>? releasing;
  Completer<void>? idle;
  DateTime used = DateTime.now();
}

class _LanAdmission {
  _LanAdmission(this.owner);
  final Object owner;
  final ready = Completer<VoidCallback?>();
  Timer? timer;
}

class _LanTransferGate {
  final _waiting = <_LanAdmission>[];
  final _owners = <Object, int>{};
  int _active = 0;
  bool _closed = false;

  Future<VoidCallback?> acquire(Object owner) {
    if (_closed || _waiting.length >= 16) return Future.value(null);
    final entry = _LanAdmission(owner);
    _waiting.add(entry);
    entry.timer = Timer(const Duration(seconds: 3), () {
      if (_waiting.remove(entry)) entry.ready.complete(null);
    });
    _pump();
    return entry.ready.future;
  }

  void _pump() {
    while (!_closed && _active < 8) {
      final index = _waiting.indexWhere(
        (entry) => (_owners[entry.owner] ?? 0) < 3,
      );
      if (index < 0) return;
      final entry = _waiting.removeAt(index);
      entry.timer?.cancel();
      _active++;
      _owners[entry.owner] = (_owners[entry.owner] ?? 0) + 1;
      var released = false;
      entry.ready.complete(() {
        if (released) return;
        released = true;
        _active--;
        final count = _owners[entry.owner]! - 1;
        if (count == 0) {
          _owners.remove(entry.owner);
        } else {
          _owners[entry.owner] = count;
        }
        _pump();
      });
    }
  }

  void close() {
    _closed = true;
    for (final entry in _waiting) {
      entry.timer?.cancel();
      entry.ready.complete(null);
    }
    _waiting.clear();
  }
}

extension LanDownloads on LanController {
  Future<void> _closeDownloadShares() async {
    _downloadGate.close();
    final shares = _downloadShares.values.toList();
    for (final share in shares) {
      share.closing = true;
      _pendingDownloadReleases.add(share);
    }
    _downloadReleaseRetry?.cancel();
    _downloadReleaseRetry = null;
    _downloadShareExpiry?.cancel();
    _downloadShareExpiry = null;
    _remoteDownloadTokens.clear();
    _remoteReleaseTokens.clear();
    _downloadAvoidUntil.clear();
    _downloadRenewal?.cancel();
    _downloadRenewal = null;
    final server = _downloadServer;
    _downloadServer = null;
    _downloadServerStarting = null;
    try {
      await server?.close(force: true);
    } finally {
      await Future.wait(
        _pendingDownloadReleases.toList().map(_disposeDownloadShare),
      );
    }
  }

  Future<Map<String, dynamic>> _downloadCatalog(
    Map<String, dynamic> body,
    LanConnection remote,
  ) async {
    if (!store.canDownload || !repository.supportsDownloads) {
      return {'items': [], 'next': ''};
    }
    if (body['catalogVersion'] == 2) {
      return _indexedDownloadCatalog(body, remote);
    }
    final after = lanText(body['after'] ?? '', 512, empty: true);
    final jobs =
        (await repository.downloads())
            .where(
              (job) =>
                  job.completed &&
                  store.allowsSource(job.drama.source) &&
                  remote.sources.contains(job.drama.source),
            )
            .toList()
          ..sort((a, b) => a.id.compareTo(b.id));
    if (!receiving || connection != remote) throw StateError('裝置連線已變更');
    final page = jobs
        .where((job) => job.id.compareTo(after) > 0)
        .take(61)
        .toList();
    return {
      'items': [
        for (final job in page.take(60))
          {
            'id': job.id,
            'drama': lanCompactDrama(job.drama).toJson(),
            'chapter': {
              'id': job.episode.id,
              'title': job.episode.title,
              'currentEpisode': job.episode.number,
            },
            'index': job.episode.number,
            'state': 'completed',
            'bytes': job.bytes,
            'actualQuality': job.actualQuality,
            'created': job.created,
          },
      ],
      'next': page.length > 60 ? page[59].id : '',
    };
  }

  Future<({List<DownloadJob> items, String next})> completedDownloads({
    String after = '',
  }) async {
    final remote = connection;
    if (remote == null || !receiving || !store.canDownload) {
      throw StateError('請先連線區網裝置');
    }
    final data = await _request('media/catalog', {
      'after': after,
    }, timeoutMs: 8000);
    if (connection != remote || !receiving) throw StateError('裝置連線已變更');
    final rows = data['items'];
    if (rows is! List || rows.length > 60) {
      throw const FormatException('區網影片列表無效');
    }
    final items = <DownloadJob>[];
    for (final row in rows) {
      final value = lanMap(row);
      final drama = lanDrama(value['drama']);
      lanText(value['id'], 512);
      final chapter = lanMap(value['chapter']);
      lanText(chapter['id'], 512, empty: true);
      lanText(chapter['title'], 300);
      items.add(DownloadJob.fromJson({...value, 'drama': drama.toJson()}));
    }
    if (items.any(
      (job) =>
          !job.completed ||
          job.id.isEmpty ||
          job.episode.number <= 0 ||
          !remote.sources.contains(job.drama.source) ||
          !store.allowsSource(job.drama.source),
    )) {
      throw const FormatException('區網影片資料無效');
    }
    return (items: items, next: lanText(data['next'] ?? '', 512, empty: true));
  }

  Future<Map<String, dynamic>> _shareDownload(
    Map<String, dynamic> body,
    LanConnection remote,
    String host,
  ) async {
    if (remote.mediaTransport < 2) {
      return {'found': false, 'upgradeRequired': true};
    }
    final intent = LanPlaybackIntent.fromJson(body['intent']);
    if (!store.canDownload ||
        !repository.supportsDownloads ||
        !store.allowsSource(intent.drama.source) ||
        !remote.sources.contains(intent.drama.source)) {
      return {'found': false};
    }
    final run = _run;
    final jobs = await repository.downloads();
    final job = jobs
        .where(
          (job) =>
              job.completed &&
              job.drama.id == intent.drama.id &&
              intent.matchesEpisode(job.episode),
        )
        .firstOrNull;
    if (job == null) return {'found': false};
    final plan = await repository.localPlayback(job.drama, job.episode);
    if (plan == null || !plan.local || plan.url.isEmpty) {
      return {'found': false};
    }
    var adopted = false;
    try {
      final file = File(plan.url);
      if (!await file.exists()) return {'found': false};
      _downloadServerStarting ??= HttpServer.bind(
        InternetAddress.loopbackIPv4,
        0,
      );
      HttpServer server;
      try {
        server = await _downloadServerStarting!;
      } catch (_) {
        _downloadServerStarting = null;
        rethrow;
      }
      if (run != _run || !receiving || connection != remote) {
        if (!identical(server, _downloadServer)) {
          await server.close(force: true);
        }
        throw StateError('裝置連線已變更');
      }
      if (_downloadServer == null) {
        _downloadServer = server;
        _downloadGate = _LanTransferGate();
        server.idleTimeout = const Duration(seconds: 15);
        server.listen((request) => unawaited(_serveDownload(request)));
      }
      if (run != _run || !receiving || connection != remote) {
        await _closeDownloadShares();
        _downloadServerStarting = null;
        throw StateError('裝置連線已變更');
      }
      await _expireDownloadShares();
      if (_downloadShares.length >= 8) throw StateError('區網分享已達上限，請稍後重試');
      final token = lanID();
      _downloadShares[token] = _LanDownloadShare(
        file,
        plan,
        remote,
        host,
        job.drama.source,
      );
      adopted = true;
      try {
        await _native('mediaPublish', {
          'token': token,
          'mediaPort': server.port,
        });
        if (!receiving || connection != remote || run != _run) {
          throw StateError('裝置連線已變更');
        }
      } catch (_) {
        await _releaseDownloadShare(token);
        rethrow;
      }
      _downloadShareExpiry ??= Timer.periodic(
        const Duration(minutes: 1),
        (_) => unawaited(
          _expireDownloadShares().catchError((Object error) {
            AppDiagnostics.record('lan_release_failed', message: error);
          }),
        ),
      );
      return {
        'found': true,
        'token': token,
        'port': local!.port,
        'secure': true,
        'file': file.uri.pathSegments.last,
        'mimeType': plan.mimeType,
        'decryptionKey': plan.decryptionKey,
        'quality': plan.quality,
      };
    } finally {
      if (!adopted) {
        final share = _LanDownloadShare(
          File(plan.url),
          plan,
          remote,
          host,
          job.drama.source,
        )..closing = true;
        await _disposeDownloadShare(share);
      }
    }
  }

  Future<void> _serveDownload(HttpRequest request) async {
    final response = request.response;
    _LanDownloadShare? reading;
    VoidCallback? release;
    try {
      final parts = request.uri.pathSegments;
      final share = parts.length >= 2 ? _downloadShares[parts[0]] : null;
      if (share == null ||
          share.closing ||
          !receiving ||
          connection != share.remote ||
          !store.canDownload ||
          !store.allowsSource(share.source) ||
          request.connectionInfo?.remoteAddress.isLoopback != true ||
          request.headers.value('origin') != null ||
          request.uri.hasQuery ||
          !{'GET', 'HEAD'}.contains(request.method) ||
          DateTime.now().difference(share.used) > const Duration(minutes: 10)) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      release = await _downloadGate.acquire(share);
      if (release == null) {
        response.statusCode = HttpStatus.serviceUnavailable;
        response.headers.set('Retry-After', '1');
        return;
      }
      if (share.closing ||
          !receiving ||
          connection != share.remote ||
          !store.canDownload ||
          !store.allowsSource(share.source)) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      if (share.transfers++ == 0) share.idle = Completer<void>();
      _markMediaActivity();
      reading = share;
      final name = parts.skip(1).join('/');
      final entry = share.file.uri.pathSegments.last;
      final hls = entry.endsWith('.m3u8');
      final nested =
          hls &&
          RegExp(
            r'^\.episodes/' +
                RegExp.escape(entry.substring(0, entry.length - 5)) +
                r'/[a-f0-9]{16,64}\.(m3u8|ts|mp4|m4s|aac|m4a|vtt|key)$',
          ).hasMatch(name);
      if (name != entry &&
          !nested &&
          (!hls ||
              !RegExp(
                r'^[a-f0-9]{16,64}\.(m3u8|ts|mp4|m4s|aac|m4a|vtt|key)$',
              ).hasMatch(name))) {
        response.statusCode = HttpStatus.notFound;
        return;
      }
      final file = File.fromUri(share.file.uri.resolve(name));
      final resolved = await file.resolveSymbolicLinks();
      final allowedParent = nested
          ? Directory.fromUri(
              share.file.parent.uri.resolve(
                '.episodes/${entry.substring(0, entry.length - 5)}/',
              ),
            )
          : share.file.parent;
      if (File(resolved).parent.path !=
          await allowedParent.resolveSymbolicLinks()) {
        response.statusCode = HttpStatus.forbidden;
        return;
      }
      final size = await file.length();
      share.used = DateTime.now();
      response.headers.set('Cache-Control', 'no-store');
      response.headers.set('Accept-Ranges', 'bytes');
      response.headers.contentType = ContentType.parse(
        name.endsWith('.m3u8')
            ? 'application/vnd.apple.mpegurl'
            : name.endsWith('.key')
            ? 'application/octet-stream'
            : name.endsWith('.ts')
            ? 'video/mp2t'
            : name == entry && share.plan.mimeType.isNotEmpty
            ? share.plan.mimeType
            : 'application/octet-stream',
      );
      var start = 0;
      var end = size - 1;
      final range = request.headers.value('range');
      if (range != null) {
        final match = RegExp(r'^bytes=(\d*)-(\d*)$').firstMatch(range);
        if (match == null ||
            size == 0 ||
            (match[1]!.isEmpty && match[2]!.isEmpty)) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set('Content-Range', 'bytes */$size');
          return;
        }
        if (match[1]!.isEmpty) {
          start = max(0, size - (int.tryParse(match[2]!) ?? 0));
        } else {
          start = int.tryParse(match[1]!) ?? size;
          if (match[2]!.isNotEmpty) {
            end = min(end, int.tryParse(match[2]!) ?? -1);
          }
        }
        if (start >= size || end < start) {
          response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
          response.headers.set('Content-Range', 'bytes */$size');
          return;
        }
        response.statusCode = HttpStatus.partialContent;
        response.headers.set('Content-Range', 'bytes $start-$end/$size');
      }
      response.contentLength = max(0, end - start + 1);
      if (request.method == 'GET') {
        response.bufferOutput = false;
        await for (final bytes in file.openRead(start, end + 1)) {
          response.add(bytes);
          await response.flush().timeout(const Duration(seconds: 15));
        }
      }
    } catch (error) {
      if (error is TimeoutException) {
        AppDiagnostics.record('lan_transfer_timeout', code: 'slow_connection');
        unawaited(
          response
              .detachSocket(writeHeaders: false)
              .then((socket) => socket.destroy())
              .catchError((Object _) {}),
        );
      }
      try {
        response.statusCode = HttpStatus.notFound;
      } catch (_) {}
    } finally {
      try {
        await response.close().timeout(const Duration(seconds: 5));
      } catch (_) {
        unawaited(
          response
              .detachSocket(writeHeaders: false)
              .then((socket) => socket.destroy())
              .catchError((Object _) {}),
        );
      }
      release?.call();
      if (reading != null) {
        reading.transfers--;
        if (reading.transfers == 0) {
          reading.idle?.complete();
          reading.idle = null;
        }
        if (reading.closing) {
          try {
            await _disposeDownloadShare(reading);
          } catch (error) {
            AppDiagnostics.record('lan_release_failed', message: error);
          }
        }
      }
    }
  }

  Future<PlaybackPlan?> downloadedPlayback(Drama drama, Episode episode) async {
    final remote = connection;
    if (remote == null ||
        !receiving ||
        !store.canDownload ||
        !store.allowsSource(drama.source) ||
        !remote.sources.contains(drama.source) ||
        remote.mediaTransport < 2) {
      return null;
    }
    final avoidKey = _downloadAvoidKey(remote.peer.id, drama, episode);
    _downloadAvoidUntil.removeWhere(
      (_, until) => !until.isAfter(DateTime.now()),
    );
    if (_downloadAvoidUntil.containsKey(avoidKey)) return null;
    String? preparedToken;
    var accepted = false;
    try {
      final data = await _request('media/prepare', {
        'intent': LanPlaybackIntent(
          drama: drama,
          episodeID: episode.id,
          episode: episode.number,
          position: 0,
        ).toJson(),
      }, timeoutMs: 4000);
      if (data['found'] != true || data['secure'] != true) return null;
      final token = lanText(data['token'], 32);
      final file = lanText(data['file'], 128);
      final port = data['port'];
      if (!RegExp(r'^[a-f0-9]{32}$').hasMatch(token) ||
          port is! int ||
          port < 1 ||
          port > 65535 ||
          !RegExp(r'^[a-zA-Z0-9._-]+$').hasMatch(file)) {
        return null;
      }
      preparedToken = token;
      final opened = await _native('mediaOpen', {
        'token': token,
        'deviceId': remote.peer.id,
        'pin': remote.peer.pin,
        'address': remote.address,
        'mediaFile': file,
      });
      final url = Uri.parse(lanText(opened['url'], 1024));
      if (url.scheme != 'http' ||
          url.host != '127.0.0.1' ||
          url.userInfo.isNotEmpty ||
          url.hasQuery) {
        throw StateError('本機影片代理位址無效');
      }
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      try {
        final request = await client
            .headUrl(url)
            .timeout(const Duration(seconds: 5));
        final response = await request.close().timeout(
          const Duration(seconds: 5),
        );
        if (response.statusCode != 200) return null;
      } finally {
        client.close(force: true);
      }
      if (!receiving || connection != remote) {
        return null;
      }
      _remoteDownloadTokens[token] = remote;
      _markMediaActivity();
      _downloadRenewal ??= Timer.periodic(
        const Duration(minutes: 2),
        (_) => unawaited(_renewDownloads()),
      );
      accepted = true;
      return PlaybackPlan(
        origin: PlaybackOrigin.lan,
        peerID: remote.peer.id,
        url: url.toString(),
        mimeType: lanText(data['mimeType'], 128, empty: true),
        decryptionKey: lanText(data['decryptionKey'], 128, empty: true),
        quality: intValue(data['quality']),
        session: 'lan-media:$token',
      );
    } catch (_) {
      return null;
    } finally {
      if (!accepted &&
          preparedToken != null &&
          connection == remote &&
          receiving) {
        await _native('mediaClose', {
          'token': preparedToken,
        }).catchError((Object _) => <String, dynamic>{});
        await _request('media/release', {
          'token': preparedToken,
        }, timeoutMs: 2000).catchError((Object _) => <String, dynamic>{});
      }
    }
  }

  String _downloadAvoidKey(String peer, Drama drama, Episode episode) =>
      '$peer:${drama.id}:${episode.id.isEmpty ? episode.number : episode.id}';

  void avoidDownloadedPlayback(String peer, Drama drama, Episode episode) {
    if (_downloadAvoidUntil.length >= 128) {
      _downloadAvoidUntil.remove(_downloadAvoidUntil.keys.first);
    }
    _downloadAvoidUntil[_downloadAvoidKey(peer, drama, episode)] =
        DateTime.now().add(const Duration(minutes: 2));
  }

  Future<void> releaseDownloadedPlayback(String session) async {
    final token = session.substring('lan-media:'.length);
    _remoteReleaseTokens.add(token);
    final remote = _remoteDownloadTokens.remove(token);
    if (_remoteDownloadTokens.isEmpty) {
      _downloadRenewal?.cancel();
      _downloadRenewal = null;
    }
    Object? closeError;
    StackTrace? closeStack;
    try {
      if (receiving) await _native('mediaClose', {'token': token});
      _remoteReleaseTokens.remove(token);
    } catch (error, stack) {
      closeError = error;
      closeStack = stack;
    }
    if (remote != null && connection == remote && receiving) {
      try {
        await _request('media/release', {
          'token': token,
        }, timeoutMs: 2000).timeout(const Duration(seconds: 3));
      } catch (error) {
        AppDiagnostics.record(
          'shutdown_external_cleanup_failed',
          stage: '通知遠端釋放影片租約',
          message: '遠端租約停止續期並等待到期：$error',
        );
      }
    }
    if (closeError != null) Error.throwWithStackTrace(closeError, closeStack!);
  }

  Future<void> _renewDownloads() async {
    if (_renewingDownloads || !receiving) return;
    _renewingDownloads = true;
    try {
      for (final entry in _remoteDownloadTokens.entries.toList()) {
        if (connection != entry.value ||
            _remoteReleaseTokens.contains(entry.key) ||
            !_remoteDownloadTokens.containsKey(entry.key)) {
          continue;
        }
        await _request('media/renew', {
          'token': entry.key,
        }, timeoutMs: 2000).catchError((Object _) => <String, dynamic>{});
      }
    } finally {
      _renewingDownloads = false;
    }
  }

  Future<void> _disposeDownloadShare(_LanDownloadShare share) {
    if (share.released) return Future<void>.value();
    _pendingDownloadReleases.add(share);
    return share.releasing ??= (() async {
      try {
        await share.idle?.future;
        if (receiving) {
          await _native('mediaUnpublish', {
            'token':
                _downloadShares.entries
                    .where((entry) => identical(entry.value, share))
                    .firstOrNull
                    ?.key ??
                '',
          }).catchError((Object _) => <String, dynamic>{});
        }
        await repository.release(share.plan.session);
        share.released = true;
        _pendingDownloadReleases.remove(share);
        if (_pendingDownloadReleases.isEmpty) {
          _downloadReleaseAttempts = 0;
          _downloadReleaseRetry?.cancel();
          _downloadReleaseRetry = null;
        }
        _downloadShares.removeWhere((_, value) => identical(value, share));
      } catch (error) {
        _scheduleDownloadReleaseRetry();
        rethrow;
      } finally {
        share.releasing = null;
      }
    })();
  }

  void _scheduleDownloadReleaseRetry() {
    if (_downloadReleaseRetry != null || _downloadReleaseAttempts >= 3) return;
    _downloadReleaseRetry = Timer(
      Duration(seconds: 5 * ++_downloadReleaseAttempts),
      () async {
        _downloadReleaseRetry = null;
        for (final share in _pendingDownloadReleases.toList()) {
          try {
            await _disposeDownloadShare(share);
          } catch (error) {
            AppDiagnostics.record('lan_release_failed', message: error);
          }
        }
        if (_pendingDownloadReleases.isEmpty) _downloadReleaseAttempts = 0;
      },
    );
  }

  Future<void> _releaseDownloadShare(String token) async {
    final share = _downloadShares[token];
    if (share == null) return;
    share.closing = true;
    await _disposeDownloadShare(share);
  }

  Future<void> _expireDownloadShares() async {
    final expired = _downloadShares.entries
        .where(
          (entry) =>
              DateTime.now().difference(entry.value.used) >
              const Duration(minutes: 10),
        )
        .map((entry) => entry.key)
        .toList();
    await Future.wait(expired.map(_releaseDownloadShare));
  }
}
