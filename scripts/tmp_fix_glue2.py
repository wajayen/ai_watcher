import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\provider_media.go")
t = p.read_text(encoding='utf-8')
assert 'source == sourceReelShort { {' in t
t = t.replace('source == sourceReelShort { {', 'source == sourceReelShort {', 1)
p.write_text(t, encoding='utf-8')
print('ok')
