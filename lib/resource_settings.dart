import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import 'models.dart';

class ResourceSettings {
  const ResourceSettings({
    this.proxyMode = 'auto',
    this.proxyUrl = '',
    this.catalogConcurrency = 3,
    this.catalogIntervalMs = 250,
    this.downloadConcurrency = 2,
    this.downloadBySource = false,
    this.downloadOnlyUnmetered = false,
    this.downloadOnlyCharging = false,
    this.downloadMinFreeMiB = 256,
    this.allowHongguoFallback = true,
    this.hongguoCookie = '',
    this.openhgSignerUrl = '',
    this.openhgSignerToken = '',
    this.asrApiUrl = 'https://api.openai.com/v1/audio/transcriptions',
    this.asrApiKey = '',
    this.asrModel = 'whisper-1',
    this.warning = '',
    this.systemProxyStatus = '',
  });
  final String proxyMode, proxyUrl, warning, systemProxyStatus;
  final int catalogConcurrency, catalogIntervalMs, downloadConcurrency;
  final bool downloadBySource, allowHongguoFallback;
  final String hongguoCookie;
  final String openhgSignerUrl, openhgSignerToken;
  final String asrApiUrl, asrApiKey, asrModel;
  final bool downloadOnlyUnmetered, downloadOnlyCharging;
  final int downloadMinFreeMiB;

  factory ResourceSettings.fromJson(Map<String, dynamic> data) =>
      ResourceSettings(
        proxyMode: data['proxyMode'] as String? ?? 'auto',
        proxyUrl: data['proxyUrl'] as String? ?? '',
        catalogConcurrency: intValue(data['catalogConcurrency']),
        catalogIntervalMs: intValue(data['catalogIntervalMs']),
        downloadConcurrency: intValue(data['downloadConcurrency']),
        downloadBySource: data['downloadBySource'] == true,
        downloadOnlyUnmetered: data['downloadOnlyUnmetered'] == true,
        downloadOnlyCharging: data['downloadOnlyCharging'] == true,
        downloadMinFreeMiB: intValue(data['downloadMinFreeMiB']),
        allowHongguoFallback: data['allowHongguoFallback'] as bool? ?? true,
        hongguoCookie: data['hongguoCookie'] as String? ?? '',
        openhgSignerUrl: data['openhgSignerURL'] as String? ?? '',
        openhgSignerToken: data['openhgSignerToken'] as String? ?? '',
        asrApiUrl: data['asrApiURL'] as String? ?? 'https://api.openai.com/v1/audio/transcriptions',
        asrApiKey: data['asrApiKey'] as String? ?? '',
        asrModel: data['asrModel'] as String? ?? 'whisper-1',
        warning: data['warning'] as String? ?? '',
        systemProxyStatus: data['systemProxyStatus'] as String? ?? '',
      );

  Map<String, dynamic> toJson() => {
    'proxyMode': proxyMode,
    'proxyUrl': proxyUrl,
    'catalogConcurrency': catalogConcurrency,
    'catalogIntervalMs': catalogIntervalMs,
    'downloadConcurrency': downloadConcurrency,
    'downloadBySource': downloadBySource,
    'downloadOnlyUnmetered': downloadOnlyUnmetered,
    'downloadOnlyCharging': downloadOnlyCharging,
    'downloadMinFreeMiB': downloadMinFreeMiB,
    'allowHongguoFallback': allowHongguoFallback,
    'hongguoCookie': hongguoCookie,
    'openhgSignerURL': openhgSignerUrl,
    'openhgSignerToken': openhgSignerToken,
    'asrApiURL': asrApiUrl,
    'asrApiKey': asrApiKey,
    'asrModel': asrModel,
  };
}

class SystemProxyMonitor with WidgetsBindingObserver {
  SystemProxyMonitor._(this.update);
  final Future<void> Function(Map<String, dynamic>) update;
  static SystemProxyMonitor? _current;
  Timer? _timer;
  bool _reading = false;

  static void start(Future<void> Function(Map<String, dynamic>) update) {
    if (!Platform.isAndroid && !Platform.isIOS) return;
    _current?._timer?.cancel();
    if (_current != null) WidgetsBinding.instance.removeObserver(_current!);
    final monitor = SystemProxyMonitor._(update);
    _current = monitor;
    WidgetsBinding.instance.addObserver(monitor);
    monitor._timer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => monitor.refresh(),
    );
    unawaited(monitor.refresh());
  }

  Future<void> refresh() async {
    if (_reading) return;
    _reading = true;
    try {
      final result = await const MethodChannel(
        'duanju/device',
      ).invokeMapMethod<String, dynamic>('systemProxy');
      if (result != null) await update(result);
    } catch (_) {
    } finally {
      _reading = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(refresh());
  }
}
