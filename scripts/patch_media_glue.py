import re
p = r'C:\ai\code\ai_watcher\native\core\provider_media.go'
t = open(p, encoding='utf-8').read()
t = re.sub(r'(fallback = [^\n]+)\t(default):', r'\1\n\t\2:', t)
open(p, 'w', encoding='utf-8').write(t)
print('glue left:', re.findall(r'fallback = [^\n]+\t', t)[:5])
