import re, os
core = r'C:\ai\code\ai_watcher\native\core'
ids = ['85xvideo','Hohoj','Javninja','Njavtv','Supjav','Javfilms','Goodav17','Getav','Ggjave','Bestjavporn','Javdock','Njav','Thanju','3kor','Av01','Tktube','Yfsp','Ikanbot']

# provider_media.go：修復黏行並砍掉全部 18 個 fallback case（大小寫不敏感）
p = os.path.join(core, 'provider_media.go')
t = open(p, encoding='utf-8').read()
t = re.sub(r'fallback = baseHanime1\tcase sourceHohoj:', 'fallback = baseHanime1\n\tcase sourceHohoj:', t)
t = re.sub(r'fallback = baseThanju\tcase sourceAv01:', 'fallback = baseThanju\n\tcase sourceAv01:', t)
for i in ids:
    t = re.sub(r'\n\tcase source%s:\n\t\tfallback = base%s\n' % (i, i), '', t, flags=re.I)
open(p, 'w', encoding='utf-8').write(t)

# search / categories / cover：大小寫不敏感移除 case 清單中的失效 id
def strip_case_ids(m):
    keep = [x for x in m.group(1).split(', ') if not re.match(r'(?i)source(%s)$' % '|'.join(i.lower() for i in ids), x)]
    return 'case ' + ', '.join(keep) + ':' if keep else ''
pat = r'case ((?:source[A-Za-z0-9]+)(?:, source[A-Za-z0-9]+)*):'
for f in ['provider_direct_video_search.go', 'app_categories.go', 'app_cover_metadata.go']:
    p = os.path.join(core, f)
    t = open(p, encoding='utf-8').read()
    t = re.sub(pat, strip_case_ids, t)
    open(p, 'w', encoding='utf-8').write(t)

# provider_direct_video.go 尾部 case 也大小寫不敏感補刀
p = os.path.join(core, 'provider_direct_video.go')
t = open(p, encoding='utf-8').read()
t = re.sub(pat, strip_case_ids, t)
open(p, 'w', encoding='utf-8').write(t)

f = os.path.join(core, 'live_ggjav_probe_test.go')
if os.path.exists(f): os.remove(f); print('removed ggjav test')
