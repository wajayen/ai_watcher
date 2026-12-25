# -*- coding: utf-8 -*-
import io
t = io.open('lib/downloads_screen.dart', 'r', encoding='utf-8', newline='').read()
anchor_l = "          PopupMenuItem(value: 'merge', child: Text('\u540c\u5287\u96c6\u5408\u4e26')),\n"
anchor_c = anchor_l.replace('\n', '\r\n')
print('lf', t.count(anchor_l), 'crlf', t.count(anchor_c))
i = t.find(anchor_c)
print(repr(t[i-20:i+len(anchor_c)+20]) if i >= 0 else 'not found')
print('case anchor lf', t.count("            case 'merge':\n              await _mergeCompletedDramas();\n"))
print('case anchor crlf', t.count("            case 'merge':\r\n              await _mergeCompletedDramas();\r\n"))
print('batch anchor', t.count('  Future<void> _batch(String command, Iterable<DownloadJob> source) async {'))
