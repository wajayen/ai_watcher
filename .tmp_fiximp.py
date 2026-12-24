s = open('native/core/provider_hongguo_bytevc2.go', encoding='utf-8').read()
old = '\t"io"\n\t"net/http"\n\t"sort"'
assert s.count(old) == 1
s = s.replace(old, '\t"io"\n\t"net/http"\n\t"sort"\n\t"strings"')
open('native/core/provider_hongguo_bytevc2.go', 'w', encoding='utf-8', newline='\n').write(s)
print('ok')
