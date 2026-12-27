import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\scripts\probe_dl7.py")
t = p.read_text(encoding='utf-8')
bad = "print('repr file seg', repr(t[t.find('PopupMenuItem(value: 'merge''):t.find('PopupMenuItem(value: 'merge')+90]))"
good = "print('repr file seg', repr(t[t.find(\"PopupMenuItem(value: 'merge'\"):t.find(\"PopupMenuItem(value: 'merge'\")+90]))"
assert bad in t
t = t.replace(bad, good, 1)
p.write_text(t, encoding='utf-8')
print('ok')
