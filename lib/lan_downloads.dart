part of 'lan_controller.dart';

class _LanDownloadShare {
  _LanDownloadShare(this.file, this.plan, this.remote, this.host, this.source);
  final File file;
  final PlaybackPlan plan;
  final LanConnection remote;
  final String host, source;
  Map<String, dynamic>? fileTransfer;
  String? preparation, verifiedPreparation;
  bool moveAllowed = false;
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
    _downloadAvoidUntil.clear();
    final server = _downloadServer;
    _downloadServer = null;
    _downloadServerStarting = null;
    await CleanupBatch().run({
      '停止遠端租約續期': _remoteLeases.reset,
      '停止分享服務': () async {
        await server?.close(force: true);
      },
      '釋放分享檔案': () async {
        await Future.wait(
          _pendingDownloadReleases.toList().map(_disposeDownloadShare),
        );
      },
    });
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
              'sequenceOrder': job.episode.sequenceOrder,
              'sequenceCount': job.episode.sequenceCount,
              'sequenceRevision': job.episode.sequenceRevision,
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
    Set<String>? requestGroup,
  }) async {
    final remote = connection;
    if (remote == null || !receiving || !store.canDownload) {
      throw StateError('請先連線區網裝置');
    }
    final data = await _request(
      'media/catalog',
      {'after': after},
      timeoutMs: 8000,
      requestGroup: requestGroup,
    );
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
    final job = intent.completedDownload(jobs);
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

  void _cancelLookupRequests(Set<String> requests) {
    for (final id in requests.toList()) {
      unawaited(
        _native('cancel', {'requestId': id}).catchError((Object error) {
          AppDiagnostics.record('lan_lookup_cancel_failed', message: error);
          return <String, dynamic>{};
        }),
      );
    }
  }

  void cancelDownloadedPlaybackLookups() {
    for (final lookup in _downloadLookups.toList()) {
      lookup.cancel();
    }
  }

  Future<void> _discardDownloadLookup(
    String token,
    LanConnection remote,
  ) async {
    await Future.wait([
      _native('mediaClose', {'token': token})
          .timeout(const Duration(seconds: 3))
          .catchError((Object _) => <String, dynamic>{}),
      if (receiving && connection == remote)
        _request('media/release', {
          'token': token,
        }, timeoutMs: 2000).catchError((Object _) => <String, dynamic>{}),
    ]);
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
    final epoch = store.profileEpoch;
    final requestGroup = <String>{};
    final lookup = LanLookupDeadline(
      downloadLookupBudget,
      () =>
          !_disposed &&
          receiving &&
          connection == remote &&
          store.profileEpoch == epoch,
      onCancel: () => _cancelLookupRequests(requestGroup),
    );
    _downloadLookups.add(lookup);
    String? preparedToken;
    var stage = 'catalog';
    var accepted = false;
    try {
      var selectedEpisode = episode;
      if (episode.id.isEmpty) {
        final candidates = await lookup.wait(
          readCompletedSeason(
            drama,
            cancelled: () => !lookup.active,
            requestGroup: requestGroup,
          ),
        );
        final match = LanPlaybackIntent(
          drama: drama,
          episodeID: '',
          episode: episode.number,
          position: 0,
        ).completedDownload(candidates);
        if (match == null) return null;
        selectedEpisode = match.episode;
      }
      stage = 'prepare';
      final data = await lookup.wait(
        _request(
          'media/prepare',
          {
            'intent': LanPlaybackIntent(
              drama: drama,
              episodeID: selectedEpisode.id,
              episode: selectedEpisode.number,
              position: 0,
            ).toJson(),
          },
          timeoutMs: 4000,
          allowStale: true,
          requestGroup: requestGroup,
        ),
        discard: (data) async {
          final token = data['token'];
          if (token is String && RegExp(r'^[a-f0-9]{32}$').hasMatch(token)) {
            await _discardDownloadLookup(token, remote);
          }
        },
      );
      if (data['found'] != true || data['secure'] != true) return null;
      final token = lanText(data['token'], 32);
      if (RegExp(r'^[a-f0-9]{32}$').hasMatch(token)) preparedToken = token;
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
      stage = 'gateway';
      final opened = await lookup.wait(
        _native('mediaOpen', {
          'token': token,
          'deviceId': remote.peer.id,
          'pin': remote.peer.pin,
          'address': remote.address,
          'mediaFile': file,
        }),
        discard: (_) => _discardDownloadLookup(token, remote),
      );
      final url = Uri.parse(lanText(opened['url'], 1024));
      if (url.scheme != 'http' ||
          url.host != '127.0.0.1' ||
          url.userInfo.isNotEmpty ||
          url.hasQuery) {
        throw StateError('本機影片代理位址無效');
      }
      stage = 'head';
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 5);
      try {
        final request = await lookup.wait(client.headUrl(url));
        final response = await lookup.wait(request.close());
        if (response.statusCode != 200) return null;
      } finally {
        client.close(force: true);
      }
      if (!lookup.active) {
        return null;
      }
      final plan = PlaybackPlan(
        origin: PlaybackOrigin.lan,
        peerID: remote.peer.id,
        url: url.toString(),
        mimeType: lanText(data['mimeType'], 128, empty: true),
        decryptionKey: lanText(data['decryptionKey'], 128, empty: true),
        quality: intValue(data['quality']),
        session: 'lan-media:$token',
      );
      _remoteLeases.add(token, remote);
      _markMediaActivity();
      accepted = true;
      return plan;
    } catch (error) {
      AppDiagnostics.record(
        'lan_lookup_fallback',
        code: lookup.expired ? 'deadline' : 'unavailable',
        message: '$stage: $error',
      );
      return null;
    } finally {
      if (!accepted && (lookup.active || lookup.expired)) {
        _downloadAvoidUntil[avoidKey] = DateTime.now().add(
          const Duration(seconds: 5),
        );
        while (_downloadAvoidUntil.length > 256) {
          _downloadAvoidUntil.remove(_downloadAvoidUntil.keys.first);
        }
      }
      lookup.cancel();
      _downloadLookups.remove(lookup);
      if (!accepted && preparedToken != null) {
        unawaited(_discardDownloadLookup(preparedToken, remote));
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
    const prefix = 'lan-media:';
    if (!session.startsWith(prefix) || session.length == prefix.length) {
      throw ArgumentError('區網播放會話無效');
    }
    await _remoteLeases.release(session.substring(prefix.length));
  }

  Future<void> _disposeDownloadShare(_LanDownloadShare share) {
    if (share.released) return Future<void>.value();
    _pendingDownloadReleases.add(share);
    return share.releasing ??= (() async {
      try {
        await share.idle?.future;
        if (share.preparation != null) {
          await repository
              .downloadTransfer('describeCancel', id: share.preparation!)
              .catchError((Object error) {
                AppDiagnostics.record(
                  'lan_preparation_cancel_failed',
                  message: error,
                );
                return <String, dynamic>{};
              });
        }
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
