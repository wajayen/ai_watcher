# -*- coding: utf-8 -*-
import io
raw = io.open('lib/downloads_screen.dart', 'rb').read()
key = b"PopupMenuItem(value: 'merge', child: Text('"
i = raw.find(key)
assert i >= 0
end = raw.find(b"')),", i)
assert end > i
inner = raw[i+len(key):end]
print('old inner bytes', repr(inner))
good = '\u540c\u5287\u96c6\u5408\u4e26'.encode('utf-8')
raw = raw[:i+len(key)] + good + raw[end:]
# 在 merge 行後插入 zip 選單項
tail = raw.find(b"',\r\n          PopupMenuItem(value: 'refresh'")
assert tail >= 0
insert_at = tail + len(b"',\r\n")
zip_line = b"          PopupMenuItem(value: 'zip', child: Text('\xe6\x89\x93\xe5\x8c\x85\xe5\x85\xa8\xe5\xad\xa3 ZIP')),\r\n"
raw = raw[:insert_at] + zip_line + raw[insert_at:]
io.open('lib/downloads_screen.dart', 'wb').write(raw)
print('written')
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
print('merge item', t.count("PopupMenuItem(value: 'merge', child: Text('\u540c\u5287\u96c6\u5408\u4e26')),"))
print('zip item', t.count("PopupMenuItem(value: 'zip', child: Text('\u6253\u5305\u5168\u5b63 ZIP')),"))
print('case zip', t.count("case 'zip':"))
print('zipSeason', t.count('_zipSeason'))
