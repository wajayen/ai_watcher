import io, glob, re
pats = ["選集", "共 ", "共$"]
for path in sorted(glob.glob(r"lib\*.dart")):
    lines = io.open(path, encoding="utf-8").read().split("\n")
    for i, l in enumerate(lines, 1):
        if "選集" in l or "共 " in l:
            print("%s:%d: %s" % (path.split("\\")[-1], i, l.strip()[:140]))
