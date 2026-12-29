# -*- coding: utf-8 -*-
import io
p = r'C:\ai\code\ai_watcher\native\core\provider_direct_video.go'
s = io.open(p, encoding='utf-8').read()
def block(lines): return '\n\n'.join(lines)
old2 = block([
'\t\t\tif address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {',
'\t\t\t\treturn address',
'\t\t\t}',
'\t\t}',
'\t}',
'\treturn ""',
'})'.replace(')',''),
])
old2 = block([
'\t\t\tif address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {',
'\t\t\t\treturn address',
'\t\t\t}',
'\t\t}',
'\t}',
'\treturn ""',
'}',
])
new2 = block([
'\t\t\tif address := providerCoverAddress(extractAttr(tag, "content"), page); address != "" {',
'\t\t\t\treturn address',
'\t\t\t}',
'\t\t}',
'\t}',
'\tfor _, image := range reDirectVideoImage.FindAllString(body, -1) {',
'\t\tclass := strings.ToLower(extractAttr(image, "class"))',
'\t\tif !strings.Contains(class, "poster-preload") && !strings.Contains(class, "fifu-featured") {',
'\t\t\tcontinue',
'\t\t}',
'\t\tfor _, attr := range []string{"data-src", "data-original", "src"} {',
'\t\t\tif address := providerCoverAddress(extractAttr(image, attr), page); address != "" {',
'\t\t\t\treturn address',
'\t\t\t}',
'\t\t}',
'\t}',
'\treturn ""',
'}',
])
assert old2 in s, 'old2 not found'
s = s.replace(old2, new2, 1)
io.open(p, 'w', encoding='utf-8').write(s)
print('patch2 ok')