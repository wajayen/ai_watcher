import io
p = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"
s = io.open(p, encoding="utf-8", newline="").read()
old = '\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") {\n\t\treturn false\n\t}'
assert s.count(old) == 1, s.count(old)
new = '\t\tstrings.Contains(html, "chl_page") || strings.Contains(html, "正在執行安全驗證") ||\n\t\tstrings.Contains(html, "window._cf_chl_opt") || strings.Contains(html, "/cdn-cgi/challenge-platform") ||\n\t\tstrings.Contains(html, "請完成安全驗證") {\n\t\treturn false\n\t}'
io.open(p, "w", encoding="utf-8", newline="").write(s.replace(old, new, 1))
print("ok")
