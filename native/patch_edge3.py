import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = '''	deadline := time.Now().Add(30 * time.Second)
	for time.Now().Before(deadline) {'''
new = '''	deadline := time.Now().Add(30 * time.Second)
	var lastErr error
	for attempt := 0; attempt < 2 && lastErr == nil; attempt++ {
		if attempt > 0 {
			u.shutdown()
			_ = os.RemoveAll(u.dir)
		}
		lastErr = u.launchAndDiscover(ctx, deadline)
	}
	if lastErr != nil {
		return lastErr
	}
	return nil
}

func (u *edgeUnlocker) launchAndDiscover(ctx context.Context, deadline time.Time) error {
	for time.Now().Before(deadline) {'''
assert old in raw
raw = raw.replace(old, new, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
