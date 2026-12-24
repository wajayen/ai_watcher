import io
s = io.open(r"C:\ai\code\ai_watcher\native\core\network_browser.go", encoding="utf-8", newline="").read()
a = '\t\t\t\t\tResponseType: "text/html", Message: "'
print("countA", s.count(a))
i = s.find("成人站源 Edge browser unlock page fetched")
print("idx", i)
print(repr(s[i-130:i+130]))
