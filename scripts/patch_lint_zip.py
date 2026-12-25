import pathlib

def patch(rel, old, new, expect=1):
    p = pathlib.Path(rel)
    raw = p.read_bytes().decode('utf-8')
    crlf = raw.replace('\r\n', '\n')
    cnt = crlf.count(old)
    assert cnt == expect, f'{rel}: {old!r} count={cnt}'
    out = crlf.replace(old, new)
    if '\r\n' in raw:
        out = out.replace('\n', '\r\n')
    p.write_bytes(out.encode('utf-8'))
    print(f'{rel}: {cnt}x')

patch('lib/downloads_screen.dart',
      "_message('一次最多打包 50 部劇，目前符合條件 ' + multi.length.toString() + ' 部');",
      "_message('一次最多打包 50 部劇，目前符合條件 ${multi.length} 部');", 1)
patch('lib/downloads_screen.dart',
      "_message('已打包 ' + paths.length.toString() + ' 部全季 ZIP：' + paths.take(3).join(' · '));",
      "_message('已打包 ${paths.length} 部全季 ZIP：${paths.take(3).join(' · ')}');", 1)
patch('lib/media_exports.dart',
      "_task('打包『' + drama.title + '』全季 ZIP', (temporary) async {",
      "_task('打包『${drama.title}』全季 ZIP', (temporary) async {", 1)
patch('lib/media_exports.dart',
      "          final entry = '第' +\n              job.episode.number.toString().padLeft(3, '0') +\n              '集' +\n              path.extension(source.path);",
      "          final entry =\n              '第${job.episode.number.toString().padLeft(3, '0')}集${path.extension(source.path)}';", 1)
print('OK')
