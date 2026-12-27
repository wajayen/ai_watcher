import re, os, glob
core = r'C:\ai\code\ai_watcher\native\core'
ids = ['85xvideo','Hohoj','Javninja','Njavtv','Supjav','Javfilms','Goodav17','Getav','Ggjave','Bestjavporn','Javdock','Njav','Thanju','3kor','Av01','Tktube','Yfsp','Ikanbot']
low = [i.lower() for i in ids]
alt = '|'.join(low)

def sub_file(path, patterns):
    t = open(path, encoding='utf-8').read()
    for pat in patterns:
        t = re.sub(pat, '', t)
    open(path, 'w', encoding='utf-8').write(t)

# provider_direct_video.go：砍掉 source/base 常量與 Site 結構體，清理尾部 switch
p = os.path.join(core, 'provider_direct_video.go')
t = open(p, encoding='utf-8').read()
t = re.sub(r'\n\tsource(?:%s)\s*=\s*"[^"]+"' % alt, '', t)
t = re.sub(r'\n\tbase(?:%s)\s*=\s*"[^"]+"' % alt, '', t)
for i in ids:
    t = re.sub(r'\n\tSite%s = directVideoSite\{.*?\n\t\}\n' % i, '', t, flags=re.S)
# 尾部 case 清單移除失效 id（保留 hayav/missav/jable/hanime1/18jav/avbebe）
def strip_case_ids(m):
    keep = [x for x in m.group(1).split(', ') if x not in ['source'+i for i in low]]
    return 'case ' + ', '.join(keep) + ':' if keep else ''
t = re.sub(r'case ((?:source(?:%s)|source[A-Za-z0-9]+)(?:, source[A-Za-z0-9]+)*):' % alt, strip_case_ids, t)
open(p, 'w', encoding='utf-8').write(t)

# provider_direct_video_search.go：逐 case 移除失效 id
p = os.path.join(core, 'provider_direct_video_search.go')
t = open(p, encoding='utf-8').read()
def strip_search_case(m):
    names = m.group(1).split(', ')
    keep = [x for x in names if x not in ['source'+i for i in low]]
    return 'case ' + ', '.join(keep) + ':' if keep else ''
t = re.sub(r'case ((?:source(?:%s)|source[A-Za-z0-9]+)(?:, source[A-Za-z0-9]+)*):' % alt, strip_search_case, t)
open(p, 'w', encoding='utf-8').write(t)

# provider_media.go：砍掉 fallback case 塊
p = os.path.join(core, 'provider_media.go')
t = open(p, encoding='utf-8').read()
for i in low:
    t = re.sub(r'\n\tcase source%s:\n\t\tfallback = base%s\n' % (i, i), '', t)
open(p, 'w', encoding='utf-8').write(t)

# network_edge_unlock.go：adultEdgeDomains 清單移除失效域名
p = os.path.join(core, 'network_edge_unlock.go')
t = open(p, encoding='utf-8').read()
domains = ['"85xvideo.com"','"hohoj.tv"','"jav.ninja"','"njavtv.com"','"supjav.com"','"javfilms.com"','"goodav17.com"','"getav.net"','"ggjav.com"','"www.bestjavporn.com"','"www.javdock.com"','"www.njav.com"','"www.thanju.com"','"3kor.com"','"www.av01.media"','"tktube.com"','"www.yfsp.tv"','"www1.ikanbot.com"']
for d in domains:
    t = t.replace(d + ', ', '').replace(', ' + d, '')
open(p, 'w', encoding='utf-8').write(t)

# app_categories.go / app_cover_metadata.go：case 清單移除失效 id
for f in ['app_categories.go', 'app_cover_metadata.go']:
    p = os.path.join(core, f)
    t = open(p, encoding='utf-8').read()
    t = re.sub(r'case ((?:source(?:%s)|source[A-Za-z0-9]+)(?:, source[A-Za-z0-9]+)*):' % alt, strip_case_ids, t)
    open(p, 'w', encoding='utf-8').write(t)

# provider_fixtures_test.go：砍掉 parseCatalog case 塊
p = os.path.join(core, 'provider_fixtures_test.go')
t = open(p, encoding='utf-8').read()
for i in low:
    t = re.sub(r'\n\tcase source%s:\n\t\treturn Site%s\.parseCatalog\(f\.Catalog\)\n' % (i, i.capitalize() if i not in ('3kor',) else '3kor'), '', t)
open(p, 'w', encoding='utf-8').write(t)

# 刪除 18 個 live 探測檔
for i in low:
    f = os.path.join(core, 'live_%s_probe_test.go' % i)
    if os.path.exists(f):
        os.remove(f)
        print('removed', f)

# source_registry.json：移除 yfsp
p = r'C:\ai\code\ai_watcher\scripts\source_registry.json'
import json
d = json.load(open(p, encoding='utf-8'))
d['sources'] = [s for s in d['sources'] if s['id'] != 'yfsp']
json.dump(d, open(p, 'w', encoding='utf-8'), ensure_ascii=False, indent=2)
print('registry now', len(d['sources']), 'sources')
