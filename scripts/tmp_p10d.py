import pathlib
p = pathlib.Path(r"test/cast_media_timeline_test.dart")
t = p.read_text(encoding="utf-8")
old = "        const Duration(microseconds: 6500000),\n      );"
new = "        const Duration(microseconds: 5500000),\n      );"
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding="utf-8")
print("fix ok")
