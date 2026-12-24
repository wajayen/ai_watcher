import io
p = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"
s = io.open(p, encoding="utf-8", newline="").read()
i = s.find("edgePageAccepted(targetURL")
print(repr(s[i:i+420]))
