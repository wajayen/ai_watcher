import io
# config_defaults.go: add desktop UA const
p = 'config_defaults.go'
s = io.open(p, encoding='utf-8').read()
old = 'xUserAgent     = "BuildID='
new = 'desktopChromeUA = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"\n\txUserAgent     = "BuildID='
assert old in s
s = s.replace(old, new, 1)
io.open(p, 'w', encoding='utf-8').write(s)

# provider_huangguo.go: dedupe hanime1 header block + add desktop UA + avbebe block
p = 'provider_huangguo.go'
s = io.open(p, encoding='utf-8').read()
dup = '''\t\t\tif providerSourceForURL(rawURL) == sourceHanime1 {
\t\t\t\treq.Header.Set("Accept", "*/*")
\t\t\t\treq.Header.Set("Cache-Control", "no-cache")
\t\t\t\treq.Header.Set("Pragma", "no-cache")
\t\t\t\treq.Header.Set("Priority", "u=1, i")
\t\t\t\treq.Header.Set("Sec-CH-UA", `"Chromium";v="142", "Not(A:Brand";v="8", "Google Chrome";v="142"`)
\t\t\t\treq.Header.Set("Sec-CH-UA-Mobile", "?0")
\t\t\t\treq.Header.Set("Sec-Fetch-Mode", "navigate")
\t\t\t\treq.Header.Set("Sec-Fetch-Site", "none")
\t\t\t\treq.Header.Set("Upgrade-Insecure-Requests", "1")
\t\t\t}
\t\t\tif providerSourceForURL(rawURL) == sourceHanime1 {
'''
one = '''\t\t\tif providerSourceForURL(rawURL) == sourceHanime1 {
\t\t\t\treq.Header.Set("User-Agent", desktopChromeUA)
'''
assert dup in s, 'dup block not found'
s = s.replace(dup, one, 1)
avbebe_anchor = '''\t\t\tif providerSourceForURL(rawURL) != "" {
\t\t\t\treq.Header.Set("Referer", providerRefererForURL(candidate, referer))'''
avbebe_block = '''\t\t\tif providerSourceForURL(rawURL) == sourceAVBebe {
\t\t\t\treq.Header.Set("User-Agent", desktopChromeUA)
\t\t\t}
''' + avbebe_anchor
assert avbebe_anchor in s
s = s.replace(avbebe_anchor, avbebe_block, 1)
io.open(p, 'w', encoding='utf-8').write(s)

# provider_media.go: map avbebe.com host
p = 'provider_media.go'
s = io.open(p, encoding='utf-8').read()
anchor = '\tcase host == "goodav17.com"'
add = '\tcase host == "avbebe.com" || strings.HasSuffix(host, ".avbebe.com"):\n\t\treturn sourceAVBebe\n' + anchor
assert anchor in s
s = s.replace(anchor, add, 1)
io.open(p, 'w', encoding='utf-8').write(s)
print('OK')
