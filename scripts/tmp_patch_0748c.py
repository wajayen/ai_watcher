p = r"C:\ai\code\ai_watcher\native\core\provider_direct_video.go"
s = open(p, encoding="utf-8").read()
old = '''		for _, candidate := range append([]string{site.base}, site.mirrors...) {
			body, err := d.fetchProviderText(ctx, address, candidate+"/")'''
new = '''		target := address
		if !strings.Contains(address, "?") {
			target += "/"
		}
		for _, candidate := range append([]string{site.base}, site.mirrors...) {
			mirrorTarget := target
			if candidate != site.base && !strings.Contains(address, "?") {
				mirrorTarget = candidate + "/"
			}
			body, err := d.fetchProviderText(ctx, address, mirrorTarget)'''
assert old in s
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched")
