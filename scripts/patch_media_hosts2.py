import re
p = r'C:\ai\code\ai_watcher\native\core\provider_media.go'
t = open(p, encoding='utf-8').read()
# 1. 拆分所有 return ... \tcase 黏行
t = re.sub(r'(return source[A-Za-z0-9]+)\tcase ', r'\1\n\tcase ', t)
# 2. 刪除仍引用失效 source 的 case 塊
dead = ['source85xvideo','sourceHohoj','sourceJavninja','sourceNjavtv','sourceSupjav','sourceJavfilms','sourceGoodav17','sourceGetav','sourceGgjave','sourceBestjavporn','sourceJavdock','sourceNjav','sourceThanju','source3kor','sourceAv01','sourceTktube','sourceYfsp','sourceIkanbot']
for s in dead:
    t = re.sub(r'\n\tcase (?:host == "[^"]+"(?: \|\| strings\.HasSuffix\(host, "\.[^"]+"\)| \|\| strings\.HasPrefix\(host, "[^"]+"\)| \|\| host == "[^"]+")*):\n\t\treturn %s\n' % s, '', t)
open(p, 'w', encoding='utf-8').write(t)
print('glue left:', len(re.findall(r'return source[A-Za-z0-9]+\t', t)))
