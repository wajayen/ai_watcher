# -*- coding: utf-8 -*-
import io
raw = io.open('lib/downloads_screen.dart', 'rb').read()
key = b"PopupMenuItem(value: 'merge', child: Text('"
i = raw.find(key)
ls = raw.rfind(b'\n', 0, i) + 1
print('prefix repr', repr(raw[ls:i]))
print('prefix len', i - ls)
core = b"PopupMenuItem(value: 'merge', child: Text('\xe5\x90\x8c\xe5\x8a\x87\xe9\x9b\x86\xe5\x90\x88\xe4\xbd\xb5')),"
print('core count', raw.count(core))
full = raw[ls:i+len(core)]
print('full repr', repr(full))
print('full count', raw.count(full))
