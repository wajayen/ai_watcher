import pathlib
p = pathlib.Path('lib/lan_sync.dart')
t = p.read_text(encoding='utf-8')
old = """    final cancelled = () =>
        _disposed || connection != remote || store.profileEpoch != epoch;
"""
new = """    bool cancelled() =>
        _disposed || connection != remote || store.profileEpoch != epoch;
"""
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding='utf-8')
print('lint fix applied')
