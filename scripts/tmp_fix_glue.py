import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\provider_media.go")
t = p.read_text(encoding='utf-8')
assert 'if if source == "" ||' in t
t = t.replace('if if source == "" ||', '\tif source == "" ||', 1)
p.write_text(t, encoding='utf-8')
print('ok')
