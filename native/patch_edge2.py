import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
stub = "func (u *edgeUnlocker) killStaleBrowserProcesses() error {\n\treturn\n\n"
assert stub in raw
raw = raw.replace(stub, "")
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
