import io
p = r'C:\ai\code\ai_watcher\native\core\provider_fixtures_test.go'
src = open(p, encoding='utf-8').read()
src = src.replace('\t"encoding/json"\n', '\t"encoding/json"\n\t"errors"\n', 1)
src = src.replace('\t"os"\n', '\t"os"\n\t"path/filepath"\n', 1)
open(p, 'w', encoding='utf-8', newline='').write(src)
print('ok')
