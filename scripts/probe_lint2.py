import json
for f, lines in [('lib/downloads_screen.dart', [302, 317]), ('lib/media_exports.dart', [87, 106, 108])]:
    s = open(f, encoding='utf-8').read().split('\n')
    for n in lines:
        print(f, n, json.dumps(s[n-1], ensure_ascii=True))
