import io, glob, sys
out=[]
for path in sorted(glob.glob(r"lib\*.dart")):
    lines = io.open(path, encoding="utf-8").read().split("\n")
    for i,l in enumerate(lines,1):
        if "episodes.length" in l or "episodeStreamTotalLabel" in l or "drama.episodes" in l or "episodes.first" in l:
            out.append("%s:%d: %s" % (path.split("\\")[-1], i, l.strip()[:150]))
sys.stdout.buffer.write(("\n".join(out)+"\n").encode("utf-8"))
print(len(out))
