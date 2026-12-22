import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = '''		`C:\Program Files\Google\Chrome\Application\chrome.exe`,
		`C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`,'''
new = '''		`C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe`,
		`C:\Program Files\Microsoft\Edge\Application\msedge.exe`,
		`C:\Program Files\Google\Chrome\Application\chrome.exe`,'''
assert old in raw
raw = raw.replace(old, new, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
