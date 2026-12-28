import io, glob, sys
out=[]
for path in sorted(glob.glob(r"native\core\*.go")):
    lines = io.open(path, encoding="utf-8").read().split("\n")
    for i,l in enumerate(lines,1):
        low = l.lower()
        if "gimy" in low or "movieffm" in low or "movieff" in low or ("category" in low and "film" in low):
            out.append("%s:%d: %s" % (path.split("\\")[-1], i, l.strip()[:150]))
sys.stdout.buffer.write(("\n".join(out)+"\n").encode("utf-8"))
print(len(out))
