# -*- coding: utf-8 -*-
import io, re
t = io.open('lib/media_exports.dart', 'r', encoding='utf-8', newline='').read()
print('archive import', t.count("import 'package:archive/archive.dart';"))
print('packSeasonZip', t.count('packSeasonZip'))
print('_task def', re.findall(r'Future<[^>]*> _task\([^)]*\)[^\n]*', t)[:2])
i = t.find('_task')
print(repr(t[i-100:i+500]))
p = io.open('pubspec.yaml', 'r', encoding='utf-8', newline='').read()
print('pubspec archive', [l for l in p.split('\n') if 'archive' in l])
print('pubspec version', [l for l in p.split('\n') if l.startswith('version:')])
