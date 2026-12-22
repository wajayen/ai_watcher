import pathlib, re
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
raw = raw.replace('cookies, cookieErr := conn.cookies(ctx, "https://18jav.tv/")', 'origin := deriveOrigin(targetURL)\n\t\tcookies, cookieErr := conn.cookies(ctx, origin)')
raw = raw.replace('if err := conn.call(ctx, "Page.navigate", map[string]any{"url": "https://18jav.tv/"}); err != nil {\n\t\t\treturn "", err\n\t\t}\n\t\tdeadline := time.Now().Add(edgeUnlockMaxWait)', 'if err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {\n\t\t\treturn "", err\n\t\t}\n\t\tdeadline := time.Now().Add(edgeUnlockMaxWait)')
raw = raw.replace('cookies, cookieErr = conn.cookies(ctx, "https://18jav.tv/")', 'cookies, cookieErr = conn.cookies(ctx, origin)')
raw = raw.replace('if err := conn.call(ctx, "Page.navigate", map[string]any{"url": "https://18jav.tv/"}); err != nil {\n\t\t\t\treturn "", err\n\t\t\t}\n\t\t\ttime.Sleep(8 * time.Second)', 'if err := conn.call(ctx, "Page.navigate", map[string]any{"url": origin}); err != nil {\n\t\t\t\treturn "", err\n\t\t\t}\n\t\t\ttime.Sleep(8 * time.Second)')
raw += "\nfunc deriveOrigin(targetURL string) string {\n\tparsed, err := url.Parse(targetURL)\n\tif err != nil || parsed.Host == \"\" {\n\t\treturn \"https://18jav.tv/\"\n\t}\n\treturn parsed.Scheme + \"://\" + parsed.Host + \"/\"\n}\n"
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
