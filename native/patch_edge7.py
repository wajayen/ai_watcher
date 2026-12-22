import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\native\core\network_edge_unlock.go")
raw = p.read_text(encoding="utf-8")
old = '''		"--window-position=-32000,-32000",
		"--window-size=1280,860",
		"--no-first-run",
		"--disable-background-timer-throttling",
		"about:blank")'''
new = '''		"--window-position=-32000,-32000",
		"--window-size=1280,860",
		"--no-first-run",
		"about:blank")'''
assert old in raw
raw = raw.replace(old, new, 1)
old2 = '''		lastErr = u.launchAndDiscover(ctx, deadline, attempt > 0)'''
new2 = '''		lastErr = u.launchAndDiscover(ctx, deadline, attempt > 0)
		if lastErr != nil && attempt == 0 {
			// Full flags intermittently drop the debug port; retry minimal.
			u.shutdown()
			_ = os.RemoveAll(u.dir)
			if err := os.MkdirAll(u.dir, 0700); err != nil {
				return err
			}
			cmd := exec.Command(u.edgePath,
				fmt.Sprintf("--remote-debugging-port=%d", u.port),
				"--remote-allow-origins=*",
				"--user-data-dir="+u.dir,
				"--no-first-run",
				"about:blank")
			cmd.Stdout = nil
			cmd.Stderr = nil
			if err := cmd.Start(); err != nil {
				return err
			}
			u.cmd = cmd
			lastErr = u.launchAndDiscover(ctx, time.Now().Add(30*time.Second), false)
		}'''
assert old2 in raw
raw = raw.replace(old2, new2, 1)
p.write_text(raw, encoding="utf-8", newline="")
print("ok")
