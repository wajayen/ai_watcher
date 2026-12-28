# -*- coding: utf-8 -*-
import io
p='lib/detail_screen.dart'
t=io.open(p,encoding='utf-8').read()
old="(isMovieDrama(drama) ? '暫時沒有可播放的分流' : '暫時沒有可播放的集數')"
new="(isMovieDrama(_detail!.drama) ? '暫時沒有可播放的分流' : '暫時沒有可播放的集數')"
assert t.count(old)==1
io.open(p,'w',encoding='utf-8',newline='').write(t.replace(old,new))
print('OK')
