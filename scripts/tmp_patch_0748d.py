p = r"C:\ai\code\ai_watcher\native\core\provider_direct_video.go"
s = open(p, encoding="utf-8").read()
old = r'''mediaURL:   regexp.MustCompile(`(?i)https://vdownload\\.hembed\\.com/\d+-\d+p\.mp4\?secure=[^"\s<>\\]+`),'''
new = r'''mediaURL:   regexp.MustCompile(`(?i)https://vdownload\.hembed\.com/\d+-\d+p\.mp4\?secure=[^"\s<>\\]+`),'''
assert old in s
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched")
