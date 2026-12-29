import pathlib
p = pathlib.Path(r"lib/cast_media_timeline.dart")
t = p.read_text(encoding="utf-8")
old = "    if (playing &&\n        !receiverPositionIsStale(receiverPosition, now: now) &&\n        drift.abs() <= _maxAudioClockDrift) {"
new = "    if (playing &&\n        !receiverPositionIsStale(receiverPosition, now: now) &&\n        drift.abs() <= _maxAudioClockDrift) {\n      // ignore: avoid_print\n      print('DRIFTDBG est=$estimated recv=$receiverPosition drift=$drift');"
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding="utf-8")
print("dbg ok")
