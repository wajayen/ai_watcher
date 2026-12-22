import 'models.dart';

DateTime? sourceTime(Object? value) {
  final time = DateTime.tryParse('$value');
  return time != null && time.year >= 2000 ? time.toLocal() : null;
}

class SourceHealthStep {
  SourceHealthStep.fromJson(Map<String, dynamic> json)
    : id = (json['id'] as String?)?.isNotEmpty == true
          ? json['id'] as String
          : const {
                  '入口与目录': 'catalog',
                  '分类': 'categories',
                  '在线搜索': 'search',
                  '搜索分页': 'searchPage',
                  '分集目录': 'detail',
                  '播放地址与播放列表': 'playlist',
                  '播放密钥': 'key',
                  '媒体连接': 'media',
                }[json['name']] ??
                '',
      name = json['name'] as String? ?? '',
      state = json['state'] as String? ?? '',
      message = json['message'] as String? ?? '',
      host = json['host'] as String? ?? '',
      httpStatus = intValue(json['httpStatus']),
      elapsedMs = intValue(json['elapsedMs']),
      cfRay = json['cfRay'] as String? ?? '';

  final String id, name, state, message, host, cfRay;
  final int httpStatus, elapsedMs;
}

class SourceHealth {
  SourceHealth.fromJson(Map<String, dynamic> json)
    : checkedAt = sourceTime(json['checkedAt']),
      state = json['state'] as String? ?? '',
      sample = json['sample'] as String? ?? '',
      steps = [
        for (final step in json['steps'] as List? ?? [])
          SourceHealthStep.fromJson(Map<String, dynamic>.from(step as Map)),
      ];

  final DateTime? checkedAt;
  final String state, sample;
  final List<SourceHealthStep> steps;
  String get stageSummary {
    String result(List<String> names) {
      final matches = steps.where((step) => names.contains(step.id));
      if (matches.any((s) => s.state == 'failed')) return '失敗';
      if (matches.any((s) => s.state == 'warning')) return '需確認';
      if (names.every(
        (name) => matches.any((s) => s.id == name && s.state == 'ok'),
      )) {
        return '通過';
      }
      return matches.isEmpty ? '未檢測' : '未完成';
    }

    final catalog = result(['catalog']);
    final detail = result(['detail']);
    final playback = result(['playlist', 'key', 'media']);
    return '目錄 $catalog · 詳情 $detail · 播放 $playback';
  }

  String get label => switch (state) {
    'ok' => '連線檢測通過',
    'catalogOnly' => '目錄與搜尋檢測完成 · 播放未檢測',
    'partial' => '部分項目需確認 · 請查看檢測詳情',
    'checking' => '檢測中',
    'failed' => '檢測未通過',
    _ => '尚未檢測',
  };
}

class SourceStatus {
  SourceStatus.fromJson(Map<String, dynamic> json)
    : source = json['source'] as String? ?? '',
      count = intValue(json['count']),
      unknownVip = intValue(json['unknownVip']),
      page = intValue(json['page']),
      hasMore = json['hasMore'] == true,
      updatedAt = sourceTime(json['updatedAt']),
      running = json['running'] == true,
      operation = json['operation'] as String? ?? '',
      stage = json['stage'] as String? ?? '',
      completed = intValue(json['completed']),
      total = intValue(json['total']),
      added = intValue(json['added']),
      error = json['error'] as String? ?? '',
      storageError = json['storageError'] as String? ?? '',
      startedAt = sourceTime(json['startedAt']),
      finishedAt = sourceTime(json['finishedAt']),
      retryAt = sourceTime(json['retryAt']),
      routeSamples = intValue(json['routeSamples']),
      routeSuccessRate = json['routeSuccessRate'] is num
          ? (json['routeSuccessRate'] as num).toDouble() * 100
          : 0.0,
      routeLatencyMs = intValue(json['routeLatencyMs']),
      health = json['health'] is Map
          ? SourceHealth.fromJson(
              Map<String, dynamic>.from(json['health'] as Map),
            )
          : null;

  final String source, operation, stage, error, storageError;
  final int count, page, completed, total, added, unknownVip;
  final bool hasMore, running;
  final DateTime? updatedAt, startedAt, finishedAt, retryAt;
  final SourceHealth? health;
  final int routeSamples, routeLatencyMs;
  final double routeSuccessRate;

  String get routeSummary {
    if (routeSamples <= 0) return '';
    return '近期解析成功率 ${routeSuccessRate.toStringAsFixed(0)}% · 平均延遲 $routeLatencyMs 毫秒（最近 $routeSamples 次）';
  }

  bool get needsVideoRetry =>
      source == 'huangguo-video' &&
      !running &&
      operation != 'recheck' &&
      retryAt != null &&
      retrySeconds == 0 &&
      DateTime.now().difference(retryAt!) < const Duration(minutes: 5);
  int get retrySeconds {
    if (retryAt == null) return 0;
    return ((retryAt!.difference(DateTime.now()).inMilliseconds / 1000).ceil())
        .clamp(0, 3600);
  }
}
