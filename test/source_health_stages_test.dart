import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/source_status.dart';

void main() {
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
}
