import pathlib
p = pathlib.Path('lib/lan_controller.dart')
t = p.read_text(encoding='utf-8')

anchor = """  Future<Map<String, dynamic>> _heartbeat(LanConnection remote) async {"""
probe = """  Future<String?> _probeBackupAddresses(LanConnection remote) async {
    final candidates = {
      ...?_peers
          .where(
            (peer) => peer.id == remote.peer.id && peer.pin == remote.peer.pin,
          )
          .firstOrNull
          ?.addresses,
      ...remote.peer.addresses,
    }.where((address) => address != remote.address).take(4).toList();
    if (candidates.isEmpty) return null;
    const slow = Duration(seconds: 99);
    final results = await Future.wait(
      candidates.map((address) async {
        final started = DateTime.now();
        try {
          await _request('status', {}, timeoutMs: 6000, address: address);
          return (address: address, elapsed: DateTime.now().difference(started));
        } catch (_) {
          return (address: address, elapsed: slow);
        }
      }),
    );
    final best = results.reduce((a, b) => a.elapsed <= b.elapsed ? a : b);
    return best.elapsed == slow ? null : best.address;
  }

"""
assert t.count(anchor) == 1
t = t.replace(anchor, probe + anchor)

old = """        final lost = terminal || !localBusy && _health.missed();
        AppDiagnostics.record("""
new = """        final lost = terminal || !localBusy && _health.missed();
        if (!terminal && !localBusy && !lost && _health.failures == 2) {
          final backup = await _probeBackupAddresses(remote);
          if (backup != null && !_disposed && connection == remote && receiving) {
            remote.address = backup;
            _health.reset();
            _heartbeatWarning = '已改用備援位址 $backup 續用連線';
            error = _heartbeatWarning;
            AppDiagnostics.record(
              'lan_heartbeat_backup_address',
              metrics: {'address': backup},
            );
            _notify();
            return;
          }
        }
        AppDiagnostics.record("""
assert t.count(old) == 1
t = t.replace(old, new)
p.write_text(t, encoding='utf-8')
print('patched lan_controller.dart heartbeat backup probe')
