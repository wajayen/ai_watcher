p = r"C:\ai\code\ai_watcher\native\core\provider_direct_video.go"
s = open(p, encoding="utf-8").read()
old = '''	var lastErr error
	maxAttempts := 1'''
new = '''	var lastErr error
	var lastBody string
	maxAttempts := 1'''
assert old in s
s = s.replace(old, new, 1)
old2 = '''				if site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0 {
					return body, nil
				}
				lastErr = fmt.Errorf("%s 頁面未取得播放位址", site.name)
				continue'''
new2 = '''				if site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0 {
					return body, nil
				}
				lastBody = body
				lastErr = fmt.Errorf("%s 頁面未取得播放位址", site.name)
				continue'''
assert old2 in s
s = s.replace(old2, new2, 1)
old3 = '''	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("%s 主站與鏡像網域都回傳空內容", site.name)'''
new3 = '''	if lastBody != "" {
		return lastBody, nil
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("%s 主站與鏡像網域都回傳空內容", site.name)'''
assert old3 in s
s = s.replace(old3, new3, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched")
