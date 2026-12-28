# -*- coding: utf-8 -*-
import io
def rep(p, old, new, count=1):
    t = io.open(p, encoding='utf-8').read()
    n = t.count(old)
    assert n == count, (p, old[:70], n, count)
    io.open(p, 'w', encoding='utf-8', newline='').write(t.replace(old, new))
    print('OK', p, old[:40])

rep('lib/home_screen.dart',
    "import 'library_updater.dart';",
    "import 'library_updater.dart';\nimport 'movie_stream.dart';")
rep('lib/home_screen.dart',
    "drama.episodes > 0 ? '${drama.episodes} 集' : '',",
    "drama.episodes > 0\n        ? episodeStreamCountLabel(drama.category, drama.episodes, movie: isMovieDrama(drama))\n        : '',")
rep('lib/media_library.dart',
    "import 'models.dart';",
    "import 'models.dart';\nimport 'movie_stream.dart';")
rep('lib/media_exports.dart',
    "'<title>${xmlText(item.drama.title)} · 合併第 ${item.episodes.first}–${item.episodes.last} 集</title>'",
    "'<title>${xmlText(item.drama.title)} · 合併${isMovieDrama(item.drama) ? '分流' : '第'}${item.episodes.first}${isMovieDrama(item.drama) ? '' : ' –第'}${item.episodes.last}${isMovieDrama(item.drama) ? '' : ' 集'}</title>'")
rep('lib/media_exports.dart',
    "'<plot>${xmlText('合併第 ${item.episodes.first}–${item.episodes.last} 集，共 ${item.episodes.length} 集。\\n${item.drama.description}')}</plot>'",
    "'<plot>${xmlText(isMovieDrama(item.drama) ? '合併分流 ${item.episodes.first}–${item.episodes.last}，共 ${item.episodes.length} 條分流。\\n${item.drama.description}' : '合併第 ${item.episodes.first}–${item.episodes.last} 集，共 ${item.episodes.length} 集。\\n${item.drama.description}')}</plot>'")
print('done')
