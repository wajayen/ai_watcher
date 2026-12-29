import io, re
p = r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go"
s = open(p, encoding="utf-8").read()
old = '''func isJableHost(hostname string) bool {'''
new = '''func isAvbebeHost(hostname string) bool {
	host := strings.ToLower(strings.TrimPrefix(hostname, "www."))
	return host == "avbebe.com" || strings.HasSuffix(host, ".avbebe.com")
}

func isJableHost(hostname string) bool {'''
assert old in s
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)

p = r"C:\ai\code\ai_watcher\native\core\network_browser.go"
s = open(p, encoding="utf-8").read()
old = '''	return isAdultBrowserHost(request.URL.Hostname())
}'''
new = '''	if isHanimeHost(request.URL.Hostname()) || isAvbebeHost(request.URL.Hostname()) {
		return false
	}
	return isAdultBrowserHost(request.URL.Hostname())
}'''
assert old in s
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)

p = r"C:\ai\code\ai_watcher\native\core\provider_direct_video.go"
s = open(p, encoding="utf-8").read()
old = '''	var lastErr error
	for _, candidate := range append([]string{site.base}, site.mirrors...) {
		body, err := d.fetchProviderText(ctx, address, candidate+"/")
		if err == nil && strings.TrimSpace(body) != "" {
			return body, nil
		}
		if err != nil {
			lastErr = err
		}
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("%s 主站與鏡像網域都回傳空內容", site.name)'''
new = '''	var lastErr error
	maxAttempts := 1
	if site.mediaURL != nil {
		maxAttempts = 3
	}
	for attempt := 1; attempt <= maxAttempts; attempt++ {
		if attempt > 1 {
			select {
			case <-time.After(time.Duration(attempt) * time.Second):
			case <-ctx.Done():
				return "", ctx.Err()
			}
		}
		for _, candidate := range append([]string{site.base}, site.mirrors...) {
			body, err := d.fetchProviderText(ctx, address, candidate+"/")
			if err == nil && strings.TrimSpace(body) != "" {
				if site.mediaURL == nil || len(siteMediaURLMatches(site, body)) > 0 {
					return body, nil
				}
				lastErr = fmt.Errorf("%s 頁面未取得播放位址", site.name)
				continue
			}
			if err != nil {
				lastErr = err
			}
		}
	}
	if lastErr != nil {
		return "", lastErr
	}
	return "", fmt.Errorf("%s 主站與鏡像網域都回傳空內容", site.name)'''
assert old in s
s = s.replace(old, new, 1)
open(p, "w", encoding="utf-8", newline="\n").write(s)
print("patched")
