import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\edge_verify_export.go")
raw = p.read_text(encoding="utf-8")
raw += "\nfunc (u *edgeUnlocker) SetAcceptGeneric() { u.accept = AcceptGeneric }\n"
p.write_text(raw, encoding="utf-8", newline="")
q = pathlib.Path(r"C:\ai\code\ai_watcher\native\catverify\main.go")
r2 = q.read_text(encoding="utf-8").replace("u.accept = core.AcceptGeneric", "u.SetAcceptGeneric()")
q.write_text(r2, encoding="utf-8", newline="")
print("ok")
