import json, sys, io
p = r"C:\Users\waja\AppData\Roaming\觀影者\觀影者\logs\events.log"
lines = io.open(p, encoding="utf-8", errors="replace").read().splitlines()
sys.stdout.buffer.write(("total %d\n" % len(lines)).encode("utf-8"))
for ln in lines[-400:]:
    low = ln.lower()
    if "lan" in low or "同步" in ln or "同步" in low or "cover" in low or "media/catalog" in low:
        sys.stdout.buffer.write((ln[:500] + "\n").encode("utf-8"))
