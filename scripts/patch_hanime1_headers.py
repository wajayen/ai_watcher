import io
p='native/core/provider_huangguo.go'
s=io.open(p,encoding='utf-8').read()
anchor='''\t\t\t\t} else {
\t\t\t\t\treq.Header.Set("Sec-Fetch-Mode", "navigate")
\t\t\t\t\treq.Header.Set("Sec-Fetch-Site", "none")
\t\t\t\t\treq.Header.Set("Upgrade-Insecure-Requests", "1")
\t\t\t\t}
\t\t\t}'''
if '\r\n' in s: anchor=anchor.replace('\n','\r\n')
assert s.count(anchor)==1, s.count(anchor)
new='''\t\t\t\t} else {
\t\t\t\t\treq.Header.Set("Sec-Fetch-Mode", "navigate")
\t\t\t\t\treq.Header.Set("Sec-Fetch-Site", "none")
\t\t\t\t\treq.Header.Set("Upgrade-Insecure-Requests", "1")
\t\t\t\t}
\t\t\t}
\t\t\tif providerSourceForURL(rawURL) == sourceHanime1 {
\t\t\t\treq.Header.Set("Accept", "*/*")
\t\t\t\treq.Header.Set("Cache-Control", "no-cache")
\t\t\t\treq.Header.Set("Pragma", "no-cache")
\t\t\t\treq.Header.Set("Priority", "u=1, i")
\t\t\t\treq.Header.Set("Sec-CH-UA", `"Chromium";v="142", "Not(A:Brand";v="8", "Google Chrome";v="142"`)
\t\t\t\treq.Header.Set("Sec-CH-UA-Mobile", "?0")
\t\t\t\treq.Header.Set("Sec-Fetch-Mode", "navigate")
\t\t\t\treq.Header.Set("Sec-Fetch-Site", "none")
\t\t\t\treq.Header.Set("Upgrade-Insecure-Requests", "1")
\t\t\t}'''
if '\r\n' in s: new=new.replace('\n','\r\n')
s=s.replace(anchor,new,1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('patched provider_huangguo.go')
