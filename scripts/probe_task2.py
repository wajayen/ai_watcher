# -*- coding: utf-8 -*-
import io
t = io.open('lib/media_library.dart', 'r', encoding='utf-8', newline='').read()
i = t.find('_task')
print(repr(t[i-40:i+700]) if i >= 0 else 'not found')
print('archive import', t.count("import 'package:archive/archive.dart';"))
print('AppFailure', t.count('class AppFailure'))
