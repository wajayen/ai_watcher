import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_browser.go")
s = p.read_text(encoding="utf-8")
old = '''	ctx := request.Context()
	if err := transport.edge.ensureBrowser(ctx); err != nil {
		return nil, "", err
	}
	conn, err := dialCDP(transport.edge.wsHost, transport.edge.wsPath)'''
new = '''	ctx := request.Context()
	unlocker, ok := transport.edge.(*edgeUnlocker)
	if !ok {
		return nil, "", errors.New("tnmr.org Edge 頁內取流不可用")
	}
	if err := unlocker.ensureBrowser(ctx); err != nil {
		return nil, "", err
	}
	conn, err := dialCDP(unlocker.wsHost, unlocker.wsPath)'''
assert old in s
s = s.replace(old, new, 1)
p.write_text(s, encoding="utf-8")
print("ok")
