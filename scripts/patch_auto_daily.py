import io
p='lib/library_updater.dart'
s=io.open(p,encoding='utf-8').read()
crlf='\r\n' in s
def conv(t): return t.replace('\n','\r\n') if crlf else t
a0='''  int _ticks = 0;'''
n0='''  int _ticks = 0;
  bool _autoRunning = false;
  static const _autoRefreshKey = 'autoRefreshLastRun';'''
a1='''    _timer = Timer.periodic(const Duration(seconds: 2), (_) {'''
n1='''    unawaited(
      Future<void>.delayed(const Duration(seconds: 20), _maybeAutoDailyRefresh),
    );
    _timer = Timer.periodic(const Duration(seconds: 2), (_) {'''
a2='''  Future<void> update(Iterable<SourceSite> sources) async {'''
n2='''  Future<void> _maybeAutoDailyRefresh() async {
    if (_autoRunning || !_valid || !repository.supportsSourceManagement) {
      return;
    }
    final last =
        DateTime.tryParse(store.preferences.getString(_autoRefreshKey) ?? '');
    if (last != null &&
        DateTime.now().difference(last) < const Duration(hours: 24)) {
      return;
    }
    _autoRunning = true;
    try {
      final failedFirst = store.sources
          .where((source) =>
              source.catalogEnabled &&
              store.allowsSource(source.id) &&
              !busy(source.id) &&
              ((_errors[source.id] ?? '').isNotEmpty ||
                  (_statuses[source.id]?.error.isNotEmpty ?? false) ||
                  _statuses[source.id]?.health?.state == 'failed'))
          .toList();
      if (failedFirst.isNotEmpty) await update(failedFirst);
      await update(
        store.sources
            .where((source) => source.catalogEnabled &&
                store.allowsSource(source.id))
            .toList(),
      );
      await store.preferences.setString(
          _autoRefreshKey, DateTime.now().toIso8601String());
    } finally {
      _autoRunning = false;
    }
  }

  Future<void> update(Iterable<SourceSite> sources) async {'''
for a,n in [(a0,n0),(a1,n1),(a2,n2)]:
    assert s.count(conv(a))==1, (a, s.count(conv(a)))
    s=s.replace(conv(a),conv(n),1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('patched library_updater.dart')
