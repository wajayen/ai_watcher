import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = '''		lastErr = u.launchAndDiscover(ctx, deadline)'''
new = '''		lastErr = u.launchAndDiscover(ctx, deadline, attempt > 0)'''
assert old in raw
raw = raw.replace(old, new, 1)
old2 = '''func (u *edgeUnlocker) launchAndDiscover(ctx context.Context, deadline time.Time) error {
	for time.Now().Before(deadline) {'''
new2 = '''func (u *edgeUnlocker) launchAndDiscover(ctx context.Context, deadline time.Time, restart bool) error {
	if restart {
		if err := u.killStaleBrowserProcesses(); err != nil {
			return err
		}
		if err := os.MkdirAll(u.dir, 0700); err != nil {
			return err
		}
		cmd := exec.Command(u.edgePath,
			fmt.Sprintf("--remote-debugging-port=%d", u.port),
			"--remote-allow-origins=*",
			"--user-data-dir="+u.dir,
			"--window-position=-32000,-32000",
			"--window-size=1280,860",
			"--no-first-run",
			"--disable-background-timer-throttling",
			"about:blank")
		cmd.Stdout = nil
		cmd.Stderr = nil
		if err := cmd.Start(); err != nil {
			return err
		}
		u.cmd = cmd
	}
	for time.Now().Before(deadline) {'''
assert old2 in raw
raw = raw.replace(old2, new2, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
