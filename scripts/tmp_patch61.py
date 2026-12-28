import pathlib

p = pathlib.Path('lib/lan_network.dart')
t = p.read_text(encoding='utf-8')

def sub(old, new):
    global t
    assert t.count(old) == 1, f'目標片段出現 {t.count(old)} 次: {old[:60]}'
    t = t.replace(old, new)

sub("""    for (final pending in _pendingScanStops.toList()) {
      final stopped = await _retireDiscovery(pending);
      if (!stopped && !_disposed) throw StateError('區網探索尚未停止，請重試');
    }
""", """    for (final pending in _pendingScanStops.toList()) {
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
""")

sub("""        _announcementRetry = DateTime(2000);
""", """        _announcementRetry = DateTime(2000);
        _announcementAttempts = 0;
""")

sub("""    _announcementRetry = DateTime.now().add(const Duration(seconds: 15));
""", """    _announcementRetry = DateTime.now().add(
      Duration(seconds: _announcementBackoffSeconds()),
    );
""")

sub("""      _registration = registration;
      _announcementPending = false;
""", """      _registration = registration;
      _announcementPending = false;
      _announcementAttempts = 0;
""")

sub("""    } catch (failure) {
      discoveryMessage = '暫時無法公告裝置，可使用本機位址手動連線';
      AppDiagnostics.record('lan_announcement_retry', message: failure);
""", """    } catch (failure) {
      _announcementAttempts += 1;
      discoveryMessage = '暫時無法公告裝置，可使用本機位址手動連線';
      AppDiagnostics.record(
        'lan_announcement_retry',
        message: failure,
        metrics: {'attempt': _announcementAttempts},
      );
""")

sub("""  Future<bool> _retireDiscovery(nsd.Discovery discovery) async {""",
"""  int _announcementBackoffSeconds() {
    final base = min(120, 15 << min(_announcementAttempts, 3));
    final jitter = (base * 0.1).round();
    final offset = jitter == 0 ? 0 : Random().nextInt(jitter * 2 + 1) - jitter;
    return max(3, base + offset);
  }

  Future<bool> _retireDiscovery(nsd.Discovery discovery) async {""")

p.write_text(t, encoding='utf-8')

c = pathlib.Path('lib/lan_controller.dart')
s = c.read_text(encoding='utf-8')
old = '  DateTime _announcementRetry = DateTime(2000);\n'
assert s.count(old) == 1
s = s.replace(old, old + '  int _announcementAttempts = 0;\n')
c.write_text(s, encoding='utf-8')
print('patched lan_network.dart + lan_controller.dart')
