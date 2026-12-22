import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = "\t\t`C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe`,"
new = "\t\t`C:\\ai\\sdk\\chrome-for-testing\\chrome-win64\\chrome.exe`,\n\t\t`C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe`,"
assert old in raw
raw = raw.replace(old, new, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
