p = r'C:\Users\waja\AppData\Local\Pub\Cache\hosted\pub.dev\archive-4.3.0\lib\src\io\zip_file_encoder.dart'
s = open(p, encoding='utf-8').read()
import re
print(re.findall(r'Future<[^>]*> (\w+)\(|void (\w+)\(', s))
print(repr(s[2000:3400]))
