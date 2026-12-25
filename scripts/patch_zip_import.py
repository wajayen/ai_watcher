import pathlib

def patch(rel, old, new, expect=1):
    p = pathlib.Path(rel)
    raw = p.read_bytes().decode('utf-8')
    crlf = raw.replace('\r\n', '\n')
    cnt = crlf.count(old)
    assert cnt == expect, f'{rel}: anchor {old!r} count={cnt} expect={expect}'
    out = crlf.replace(old, new)
    if '\r\n' in raw:
        out = out.replace('\n', '\r\n')
    p.write_bytes(out.encode('utf-8'))
    print(f'{rel}: patched {cnt}x')

patch('lib/media_library.dart',
      "import 'package:archive/archive.dart';",
      "import 'package:archive/archive_io.dart';", 1)
patch('lib/media_exports.dart',
      'throw const AppFailure(',
      'throw AppFailure(', 2)
print('OK')
