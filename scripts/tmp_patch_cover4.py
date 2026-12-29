# -*- coding: utf-8 -*-
import io
p = r'C:\ai\code\ai_watcher\native\core\provider_direct_video.go'
s = io.open(p, encoding='utf-8').read()
def block(lines): return '\n\n'.join(lines)
old1 = block([
'\t\tcover := covers[id]',
'\t\tif cover == "" {',
'\t\t\tfor _, image := range reDirectVideoImage.FindAllString(link[1], -1) {',
'\t\t\t\tfor _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {',
'\t\t\t\t\tcover = providerCoverAddress(extractAttr(image, attr), site.base)',
'\t\t\t\t\tif cover != "" {',
'\t\t\t\t\t\tbreak',
'\t\t\t\t\t}',
'\t\t\t\t}',
'\t\t\t\tif cover != "" {',
'\t\t\t\t\tcovers[id] = cover',
'\t\t\t\t\tbreak',
'\t\t\t\t}',
'\t\t\t}',
'\t\t}',
])
new1 = block([
'\t\tcover := covers[id]',
'\t\tif cover == "" {',
'\t\t\tfor _, image := range reDirectVideoImage.FindAllString(link[1], -1) {',
'\t\t\t\tif strings.Contains(strings.ToLower(image), "placeholder") {',
'\t\t\t\t\tcontinue',
'\t\t\t\t}',
'\t\t\t\tfor _, attr := range []string{"data-src", "data-original", "data-lazy-src", "src"} {',
'\t\t\t\t\tif address := providerCoverAddress(extractAttr(image, attr), site.base); address != "" {',
'\t\t\t\t\t\tcover = address',
'\t\t\t\t\t\tbreak',
'\t\t\t\t\t}',
'\t\t\t\t}',
'\t\t\t}',
'\t\t\tif cover != "" {',
'\t\t\t\tcovers[id] = cover',
'\t\t\t}',
'\t\t}',
])
assert old1 in s, 'old1 not found'
s = s.replace(old1, new1, 1)
io.open(p, 'w', encoding='utf-8').write(s)
print('patch1 ok')