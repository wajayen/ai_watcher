import pathlib
q = pathlib.Path(r"C:\ai\code\ai_watcher\native\catverify\main.go")
raw = q.read_text(encoding="utf-8")
raw = raw.replace("u.SetAcceptGeneric()", "")
raw = raw.replace("""	for i, target := range urls {
		html, err := u.FetchPageForVerify(ctx, target)""",
"""	for i, target := range urls {
		u.accept = siteAccept(target)
		html, err := u.FetchPageForVerify(ctx, target)""")
raw += """
func siteAccept(target string) func(string, string, string) bool {
	if strings.Contains(target, "missav") {
		return func(targetURL, href, html string) bool {
			if !strings.Contains(href, "missav.ws") {
				return false
			}
			if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") {
				return false
			}
			return strings.Contains(html, "video.player") || strings.Contains(html, "surrit.com") || strings.Contains(html, ".m3u8")
		}
	}
	if strings.Contains(target, "jable") {
		return func(targetURL, href, html string) bool {
			if !strings.Contains(href, "jable.tv") {
				return false
			}
			if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") {
				return false
			}
			return strings.Contains(html, ".m3u8") || strings.Contains(html, "hls") || strings.Contains(html, "videos/")
		}
	}
	return AcceptGeneric
}
"""
q.write_text(raw, encoding="utf-8", newline="")
print("ok")
