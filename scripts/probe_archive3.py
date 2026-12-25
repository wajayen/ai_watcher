import re
p = r'C:\Users\waja\AppData\Local\Pub\Cache\hosted\pub.dev\archive-4.3.0\lib\archive.dart'
s = open(p, encoding='utf-8').read()
print(repr(s[-1500:]))
