import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/source_status.dart';

void main() {
  test('stable step ids take precedence over translated names', () {
    final report = SourceHealth.fromJson({
      'steps': [
        {'id': 'catalog', 'name': '入口', 'state': 'ok'},
        {'id': 'detail', 'name': '入口与目录', 'state': 'failed'},
      ],
    });
    expect(report.stageSummary, '目錄 通過 · 詳情 失敗 · 播放 未檢測');
  });
  test('video cooldown permits one foreground retry', () {
    bool ready(int offset, String operation) => SourceStatus.fromJson({
      'source': 'huangguo-video',
      'retryAt': DateTime.now()
          .add(Duration(seconds: offset))
          .toIso8601String(),
      'operation': operation,
    }).needsVideoRetry;
    expect(ready(60, 'check'), isFalse);
    expect(ready(-2, 'detail'), isTrue);
    expect(ready(-2, 'recheck'), isFalse);
    expect(ready(-600, 'check'), isFalse);
  });
  test('health reports distinguish skipped playback and incomplete probes', () {
    String summary(Map<String, String> values) => SourceHealth.fromJson({
      'steps': [
        for (final e in values.entries) {'name': e.key, 'state': e.value},
      ],
    }).stageSummary;
    final steps = {'入口与目录': 'ok', '分集目录': 'failed'};
    expect(summary(steps), '目錄 通過 · 詳情 失敗 · 播放 未檢測');
    steps['分集目录'] = 'ok';
    steps['播放地址与播放列表'] = 'ok';
    expect(summary(steps), contains('播放 未完成'));
    steps['播放密钥'] = 'ok';
    steps['媒体连接'] = 'failed';
    expect(summary(steps), contains('播放 失敗'));
    steps['媒体连接'] = 'ok';
    expect(summary(steps), '目錄 通過 · 詳情 通過 · 播放 通過');
  });
  test('route telemetry summary shows success rate and latency', () {
    final withTelemetry = SourceStatus.fromJson({
      'routeSamples': 8,
      'routeSuccessRate': 0.75,
      'routeLatencyMs': 640,
    });
    expect(withTelemetry.routeSummary, '近期解析成功率 75% · 平均延遲 640 毫秒（最近 8 次）');
    expect(SourceStatus.fromJson({}).routeSummary, isEmpty);
  });
}
