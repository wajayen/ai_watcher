# -*- coding: utf-8 -*-
import io
raw = io.open('lib/downloads_screen.dart', 'rb').read()
key = b"PopupMenuItem(value: 'merge', child: Text('"
i = raw.find(key)
ls = raw.rfind(b'\n', 0, i) + 1
print('line prefix', repr(raw[ls:i]))
end = raw.find(b"')),", i)
good = '\u540c\u5287\u96c6\u5408\u4e26'.encode('utf-8')
assert raw[i+len(key):end] == good, repr(raw[i+len(key):end])
tail = raw.find(b"\r\n          PopupMenuItem(value: 'refresh'", end)
assert tail >= 0
insert_at = tail + 2
zip_line = b"          PopupMenuItem(value: 'zip', child: Text('\xe6\x89\x93\xe5\x8c\x85\xe5\x85\xa8\xe5\xad\xa3 ZIP')),\r\n"
raw = raw[:insert_at] + zip_line + raw[insert_at:]
io.open('lib/downloads_screen.dart', 'wb').write(raw)
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
print('zip item', t.count("PopupMenuItem(value: 'zip', child: Text('\u6253\u5305\u5168\u5b63 ZIP')),"))
print('case zip', t.count("case 'zip':"))
print('zipSeason', t.count('_zipSeason'))
print('batch anchor', t.count('  Future<void> _batch(String command, Iterable<DownloadJob> source) async {'))
print('case merge anchor', t.count("            case 'merge':\r\n              await _mergeCompletedDramas();\r\n"))
