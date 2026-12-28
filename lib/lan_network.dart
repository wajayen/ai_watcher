part of 'lan_controller.dart';

extension LanNetworkMaintenance on LanController {
  Future<void> refreshConnection() => _checkLocalNetwork(force: true);

  Future<void> _recoverLocalReceiver() async {
    if (_disposed ||
        !enabled ||
        store.locked ||
        _recoveringLocal ||
        _startingLocal ||
        _networkObservation.elapsed < _localRetryAt) {
      return;
    }
    _recoveringLocal = true;
    final run = ++_run;
    _syncTicket++;
    final resumeSync = _syncing || _librarySyncing;
    try {
      _lifecycle = _lifecycle.catchError((Object _) {}).then((_) async {
        if (!_disposed && run == _run && enabled) await _reconcile();
      });
      await _lifecycle;
      if (!_disposed && run == _run && receiving) {
        _localRetryAt = Duration.zero;
        AppDiagnostics.record('lan_receiver_recovered');
        if (resumeSync) {
          await _syncWork;
          await synchronize(automatic: true).catchError((Object _) {});
        }
      }
    } catch (failure) {
      _localRetryAt = _networkObservation.elapsed + const Duration(seconds: 15);
      error = failure.toString();
      _notify();
    } finally {
      _recoveringLocal = false;
    }
  }

  Future<void> _checkLocalNetwork({bool force = false}) async {
    if (_disposed || !enabled || store.locked || _networkChecking) return;
    if (!receiving) {
      await _recoverLocalReceiver();
      return;
    }
    _networkChecking = true;
    final run = _run, generation = _generation;
    try {
      final info = await _native('networkState');
      if (_disposed || run != _run || generation != _generation) return;
      if (info['alive'] != true) {
        await _recoverLocalReceiver();
        return;
      }
      _networkWarning = false;
      _networkMediaActive = info['mediaActive'] == true;
      _resourceSnapshot = await LanBackground.snapshot();
      if (_disposed || run != _run) return;
      if (_resourceSnapshot['active'] == false) {
        if (_foregroundStartDenied) {
          _foregroundStartPending = true;
        } else {
          await LanBackground.setActive(true);
        }
      }
      final change = _networkObservation.observe(
        (info['addresses'] as List? ?? []).whereType<String>(),
        revision: intValue(_resourceSnapshot['networkRevision']),
      );
      if (force ||
          change == LanNetworkChange.changed ||
          change == LanNetworkChange.resumed) {
        final refreshed = await _native('networkChanged');
        if (_disposed || run != _run || generation != _generation) return;
        if (refreshed['alive'] != true) {
          await _recoverLocalReceiver();
          return;
        }
        final peer = LanPeer.fromJson(refreshed);
        if (local != null && (peer.id != local!.id || peer.pin != local!.pin)) {
          throw AppFailure('本機區網身分已變更，請重新啟動服務', code: 'lan_identity');
        }
        local = peer;
        retryPolicy.networkChanged();
        _health.healthy();
        _retryAt = DateTime(2000);
        _lastAutomatic = DateTime(2000);
        _downloadAvoidUntil.clear();
        _announcementPending = true;
        _announcementRetry = DateTime(2000);
        _announcementAttempts = 0;
        await rescan();
        AppDiagnostics.record(
          'lan_network_recovered',
          metrics: {
            'reason': change.name,
            'addressCount': peer.addresses.length,
          },
        );
        _notify();
      }
      if (_announcementPending &&
          !DateTime.now().isBefore(_announcementRetry)) {
        await _refreshAnnouncement();
      }
      final now = _networkObservation.elapsed;
      if (_lastResourceReport == null ||
          now - _lastResourceReport! >= const Duration(minutes: 1)) {
        _lastResourceReport = now;
        AppDiagnostics.record(
          'lan_resource_snapshot',
          metrics: {
            ..._resourceSnapshot,
            'mediaActive': _networkMediaActive,
            'pendingDiscoveryStops': _pendingScanStops.length,
          },
        );
      }
    } catch (failure) {
      if (!_networkWarning) {
        AppDiagnostics.record('lan_network_status_failed', message: failure);
      }
      _networkWarning = true;
    } finally {
      _networkChecking = false;
    }
  }

  Future<void> _refreshAnnouncement() async {
    if (_pendingAnnouncement != null || !receiving) return;
    final run = _run;
    _announcementRetry = DateTime.now().add(
      Duration(seconds: _announcementBackoffSeconds()),
    );
    try {
      final previous = _registration;
      if (previous != null) {
        await nsd.unregister(previous).timeout(const Duration(seconds: 4));
        if (identical(_registration, previous)) _registration = null;
      }
      if (_disposed || run != _run || !receiving || local == null) return;
      var abandoned = false;
      final starting = nsd.register(
        nsd.Service(
          name: 'Zgj-${local!.id.substring(0, 12)}',
          type: LanController.serviceType,
          port: local!.port,
          txt: {
            for (final entry in {
              'id': local!.id,
              'name': deviceName,
              'pin': local!.pin,
              'kind': kind,
              'v': '1',
              'caps': 'sync,play,downloads',
            }.entries)
              entry.key: Uint8List.fromList(utf8.encode(entry.value)),
          },
        ),
      );
      _pendingAnnouncement = starting;
      starting
          .then((late) async {
            if (abandoned || _disposed || run != _run) {
              await nsd.unregister(late).catchError((Object failure) {
                AppDiagnostics.record(
                  'lan_announcement_cleanup_failed',
                  message: failure,
                );
              });
            }
          })
          .catchError((Object failure) {
            AppDiagnostics.record(
              'lan_announcement_start_failed',
              message: failure,
            );
          })
          .whenComplete(() {
            if (identical(_pendingAnnouncement, starting)) {
              _pendingAnnouncement = null;
            }
          })
          .ignore();
      final registration = await starting.timeout(
        const Duration(seconds: 5),
        onTimeout: () {
          abandoned = true;
          throw TimeoutException('區網公告尚未完成');
        },
      );
      if (_disposed || run != _run || !receiving) {
        await nsd.unregister(registration);
        return;
      }
      _registration = registration;
      _announcementPending = false;
      _announcementAttempts = 0;
    } catch (failure) {
      _announcementAttempts += 1;
      discoveryMessage = '暫時無法公告裝置，可使用本機位址手動連線';
      AppDiagnostics.record(
        'lan_announcement_retry',
        message: failure,
        metrics: {'attempt': _announcementAttempts},
      );
    }
  }

  int _announcementBackoffSeconds() {
    final base = min(120, 15 << min(_announcementAttempts, 3));
    final jitter = (base * 0.1).round();
    final offset = jitter == 0 ? 0 : Random().nextInt(jitter * 2 + 1) - jitter;
    return max(3, base + offset);
  }

  Future<bool> _retireDiscovery(nsd.Discovery discovery) async {
    discovery.removeListener(_discovered);
    _pendingScanStops.add(discovery);
    try {
      await nsd.stopDiscovery(discovery).timeout(const Duration(seconds: 4));
      _pendingScanStops.remove(discovery);
      _scanStopWarning = false;
      return true;
    } catch (failure) {
      if (!_scanStopWarning) {
        AppDiagnostics.record('lan_discovery_stop_failed', message: failure);
      }
      _scanStopWarning = true;
      return false;
    }
  }

  Future<void> _closeDiscovery() async {
    final discovery = _discovery;
    _discovery = null;
    if (discovery != null) _pendingScanStops.add(discovery);
    for (final pending in _pendingScanStops.toList()) {
      var stopped = await _retireDiscovery(pending);
      if (!stopped && !_disposed) stopped = await _retireDiscovery(pending);
      if (!stopped) {
        _pendingScanStops.remove(pending);
        _scanStopWarning = false;
        AppDiagnostics.record(
          'lan_discovery_forced_close',
          message: '區網探索停止失敗，已強制移除以免關閉流程卡住',
        );
      }
    }
  }

  Future<void> _maintainDiscovery() async {
    if (_rescanWork != null || !receiving) return;
    for (final pending in _pendingScanStops.toList()) {
      await _retireDiscovery(pending);
    }
    if (_pendingScanStops.isNotEmpty) return;
    final action = _discoverySchedule.next(
      discovering: _discovery != null,
      connected: connection != null,
      unhealthy: _health.failures > 0,
    );
    if (action == LanDiscoveryAction.start) await rescan();
    if (action == LanDiscoveryAction.stop) {
      final discovery = _discovery;
      _discovery = null;
      if (discovery != null) await _retireDiscovery(discovery);
      _discoverySchedule.stopped();
      await _updateBackgroundResources();
    }
  }

  void _markMediaActivity() {
    _streamingUntil = _networkObservation.elapsed + const Duration(seconds: 10);
    unawaited(_updateBackgroundResources());
  }

  Future<void> _updateBackgroundResources({bool? discovering}) async {
    if (_disposed || !receiving) return;
    final generation = _generation;
    final streaming =
        _networkMediaActive ||
        _networkObservation.elapsed < _streamingUntil ||
        _downloadShares.values.any((share) => share.transfers > 0);
    final scanning = discovering ?? _discovery != null;
    final key = '$streaming:$scanning';
    if (_resourceMode == key) return;
    try {
      await LanBackground.setMode(streaming: streaming, discovering: scanning);
      if (_generation == generation) _resourceMode = key;
      _resourceWarning = false;
    } catch (failure) {
      if (!_resourceWarning) {
        AppDiagnostics.record('lan_resource_update_failed', message: failure);
      }
      _resourceWarning = true;
    }
  }
}
