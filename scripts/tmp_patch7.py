# -*- coding: utf-8 -*-
import io
p = 'lib/lan_conflicts_screen.dart'
t = io.open(p, encoding='utf-8').read()
def rep(old, new, count=1):
    global t
    n = t.count(old)
    assert n == count, (old[:70], n, count)
    t = t.replace(old, new)
    print('OK', old[:50], count)
rep("import 'movie_stream.dart';\n", "import 'models.dart';\nimport 'movie_stream.dart';\n")
rep('String _value(String field, Object? value, String category) {', 'String _value(String field, Object? value, Drama drama) {')
rep("""    final label = number is num
        ? episodeStreamLabel(category, number.toInt())
        : '第 $number 集';""",
"""    final label = number is num
        ? episodeStreamLabel(drama.category, number.toInt(), movie: isMovieDrama(drama))
        : isMovieDrama(drama)
              ? '分流 $number'
              : '第 $number 集';""")
rep('                                        record.drama.category,', '                                        record.drama,')
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('done')
