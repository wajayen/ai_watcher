import pathlib
p = pathlib.Path(r"test/cast_media_timeline_test.dart")
t = p.read_text(encoding="utf-8")
old = "        position: const Duration(seconds: 2750),"
new = "        position: const Duration(microseconds: 2750000),"
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding="utf-8")

p = pathlib.Path(r"lib/cast_media_timeline.dart")
t = p.read_text(encoding="utf-8")
old = "    // ignore: avoid_print\n    print('CONDDBG playing=$playing stale=${receiverPositionIsStale(receiverPosition, now: now)} drift=$drift est=$estimated recv=$receiverPosition');\n"
assert t.count(old) == 1
p.write_text(t.replace(old, ""), encoding="utf-8")
print("fix ok")
