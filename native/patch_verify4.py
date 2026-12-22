import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\edge_verify_export.go")
raw = p.read_text(encoding="utf-8")
raw += "\nfunc (u *edgeUnlocker) SetAccept(fn func(string, string, string) bool) { u.accept = fn }\n"
p.write_text(raw, encoding="utf-8", newline="")
q = pathlib.Path(r"C:\ai\code\ai_watcher\native\catverify\main.go")
r2 = q.read_text(encoding="utf-8")
r2 = r2.replace("u.accept = siteAccept(target)", "u.SetAccept(siteAccept(target))")
r2 = r2.replace("return AcceptGeneric", "return core.AcceptGeneric")
q.write_text(r2, encoding="utf-8", newline="")
print("ok")
