import re
p = r'C:\ai\code\ai_watcher\native\core\provider_media.go'
t = open(p, encoding='utf-8').read()
ids = ['85xvideo','Hohoj','Javninja','Njavtv','Supjav','Javfilms','Goodav17','Getav','Ggjave','Bestjavporn','Javdock','Njav','Thanju','3kor','Av01','Tktube','Yfsp','Ikanbot']
for i in ids:
    t = re.sub(r'\n\tcase host == "[^"]+"(?: \|\| strings\.HasSuffix\(host, "\.[^"]+"\)| \|\| host == "[^"]+")*:\n\t\treturn source%s\n' % i, '', t, flags=re.I)
t = re.sub(r'\n\tcase host == "[^"]+" && strings\.HasSuffix\(host, "\.[^"]+"\):\n\t\treturn source%s\n' % '3kor', '', t, flags=re.I)
# providerURLCandidates 條件移除失效 id
def strip_ids(m):
    keep = [x for x in m.group(1).split(' || ') if not re.match(r'(?i)source(%s)$' % '|'.join(i.lower() for i in ids), x)]
    return ' || '.join(keep)
t = re.sub(r'(source == source[A-Za-z0-9]+(?: \|\| source == source[A-Za-z0-9]+)+)', strip_ids, t)
open(p, 'w', encoding='utf-8').write(t)
print('done')
