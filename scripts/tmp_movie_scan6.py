import io, sys
out=[]
for path, pats in [(r"lib\models.dart", ["category", "CategoryName"]), (r"native\core\app_runtime.go", ["Category", "category"])]:
    lines = io.open(path, encoding="utf-8").read().split("\n")
    for i,l in enumerate(lines,1):
        if any(p in l for p in pats):
            out.append("%s:%d: %s" % (path.split("\\")[-1], i, l.strip()[:160]))
sys.stdout.buffer.write(("\n".join(out)+"\n").encode("utf-8"))
