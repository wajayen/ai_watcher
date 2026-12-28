# -*- coding: utf-8 -*-
import io
p='lib/media_exports.dart'
t=io.open(p,encoding='utf-8').read()
old="'<title>${xmlText(item.drama.title)} · 合併${isMovieDrama(item.drama) ? '分流' : '第'}${item.episodes.first}${isMovieDrama(item.drama) ? '' : ' –第'}${item.episodes.last}${isMovieDrama(item.drama) ? '' : ' 集'}</title>'"
new="""'<title>${xmlText(item.drama.title)} · 合併${isMovieDrama(item.drama) ? '分流' : '第'}${item.episodes.first}${isMovieDrama(item.drama) ? '' : '–第${item.episodes.last}集'}</title>'"""
assert t.count(old)==1
io.open(p,'w',encoding='utf-8',newline='').write(t.replace(old,new))
print('OK')
