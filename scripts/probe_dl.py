# -*- coding: utf-8 -*-
import io, re
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
print([repr(m.group(0)) for m in re.finditer(r"PopupMenuItem\(value: 'merge'[^\n]*", t)])
print('case merge count', t.count("case 'merge':"))
print('case zip count', t.count("case 'zip':"))
print('zipSeason count', t.count('_zipSeason'))
print('PopupMenuItem zip count', t.count("PopupMenuItem(value: 'zip'"))
print('_batch count', t.count('Future<void> _batch(String command, Iterable<DownloadJob> source) async {'))
