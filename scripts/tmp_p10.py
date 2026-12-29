import pathlib, re

for slot in [r"C:\ai\code\ai_watcher\pubspec.yaml", r"D:\antigravity\ai_watcher\pubspec.yaml"]:
    p = pathlib.Path(slot)
    t = p.read_text(encoding="utf-8")
    m = re.search(r"^version:\s*.+$", t, re.M)
    assert m, slot
    t = t[:m.start()] + "version: 0.7.38+60038" + t[m.end():]
    p.write_text(t, encoding="utf-8")

p = pathlib.Path(r"lib/cast_media_timeline.dart")
t = p.read_text(encoding="utf-8")
old = "      _audioClockOffset += Duration(\n        microseconds: (drift.inMicroseconds * _audioClockOffsetGain).round(),\n      );"
new = "      _audioClockOffset = Duration(\n        microseconds: receiverPosition.inMicroseconds - estimated.inMicroseconds,\n      );"
assert t.count(old) == 1
t = t.replace(old, new)
old2 = "  static const double _audioClockOffsetGain = 0.25;\n"
assert t.count(old2) == 1
t = t.replace(old2, "")
p.write_text(t, encoding="utf-8")
print("patch ok")
