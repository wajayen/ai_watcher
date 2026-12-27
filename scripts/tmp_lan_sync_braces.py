import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('lib/lan_sync.dart')
t = p.read_text(encoding='utf-8')
pairs = [
('''      if (_disposed || connection != remote || store.profileEpoch != epoch)
        return;''',
'''      if (_disposed || connection != remote || store.profileEpoch != epoch) {
        return;
      }'''),
('''        if (!store.allowsSource(drama.source) ||
            !remote.sources.contains(drama.source))
          continue;''',
'''        if (!store.allowsSource(drama.source) ||
            !remote.sources.contains(drama.source)) {
          continue;
        }'''),
]
for old, new in pairs:
    print('替換:', t.count(old))
    t = t.replace(old, new)
p.write_text(t, encoding='utf-8')
