import pathlib
p = pathlib.Path(r"lib/cast_media_timeline.dart")
t = p.read_text(encoding="utf-8")
old = "    final drift = receiverPosition - (estimated + _audioClockOffset);"
new = "    final drift = receiverPosition - estimated;"
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding="utf-8")

p = pathlib.Path(r"test/cast_media_timeline_test.dart")
t = p.read_text(encoding="utf-8")
old = """      timeline.observe(
        position: const Duration(seconds: 2),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start.add(const Duration(seconds: 1)),
      );

      expect(timeline.audioClockOffset, const Duration(microseconds: 187500));
      expect(
        timeline.position(
          Duration.zero,
          now: start.add(const Duration(seconds: 3)),
        ),
        const Duration(microseconds: 4187500),
      );"""
new = """      timeline.observe(
        position: const Duration(seconds: 2750),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start.add(const Duration(seconds: 1)),
      );

      expect(timeline.audioClockOffset, const Duration(microseconds: 750000));
      expect(
        timeline.position(
          Duration.zero,
          now: start.add(const Duration(seconds: 3)),
        ),
        const Duration(microseconds: 6500000),
      );"""
assert t.count(old) == 1
p.write_text(t.replace(old, new), encoding="utf-8")
print("patch ok")
