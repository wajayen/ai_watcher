import io
p = r"C:\ai\code\ai_watcher\pubspec.yaml"
s = io.open(p, encoding="utf-8", newline="").read()
assert "version: 0.6.60+60060" in s
io.open(p, "w", encoding="utf-8", newline="").write(s.replace("version: 0.6.60+60060", "version: 0.6.61+60061", 1))

p2 = r"C:\ai\code\ai_watcher\docs\improvement_backlog.md"
s2 = io.open(p2, encoding="utf-8", newline="").read()
old = "| 6 | 18jav 完整 Cloudflare 指紋繞過（JS Challenge 與 TLS 指紋一致性） | pending |"
assert old in s2
io.open(p2, "w", encoding="utf-8", newline="").write(s2.replace(old, "| 6 | 18jav 完整 Cloudflare 指紋繞過（JS Challenge 與 TLS 指紋一致性） | done（0.6.61） |", 1))
print("ok")
