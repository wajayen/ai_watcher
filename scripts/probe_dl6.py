# -*- coding: utf-8 -*-
import io, sys
raw = io.open('lib/downloads_screen.dart', 'rb').read()
key = b"PopupMenuItem(value: 'merge', child: Text('"
positions = []
start = 0
while True:
    p = raw.find(key, start)
    if p < 0: break
    positions.append(p)
    start = p + 1
print('positions', positions)
for p in positions:
    end = raw.find(b"')),", p)
    inner = raw[p+len(key):end]
    sys.stdout.buffer.write(b'pos %d inner %r decoded %r\n' % (p, inner, inner.decode('utf-8', errors='replace').encode('utf-8')))
