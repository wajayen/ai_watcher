import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = "\t\t`C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe`,\n\t\t`C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe`,"
new = "\t\t`C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe`,\n\t\t`C:\\Program Files (x86)\\Microsoft\\Edge\\Application\\msedge.exe`,\n\t\t`C:\\Program Files\\Microsoft\\Edge\\Application\\msedge.exe`,"
assert old in raw, raw[raw.find('candidates :='):raw.find('candidates :=')+400]
raw = raw.replace(old, new, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
