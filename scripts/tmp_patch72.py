import pathlib
p = pathlib.Path('native/core/app_lan_http.go')
lines = p.read_text(encoding='utf-8').split('\n')
# 找到舊條件行與其後錯亂區塊，整段重建
start = next(i for i, ln in enumerate(lines) if 'if len(link.rates) < 128 || link.rates[host].count > 0 {' in ln)
end = next(i for i, ln in enumerate(lines[start:]) if ln.strip() == 'link.rates[host] = rate' ) + start
block = [
'\tif len(link.rates) >= 128 {',
'\t\tif _, exists := link.rates[host]; !exists {',
'\t\t\tvar oldest, oldestAddress string',
'\t\t\tfor address, entry := range link.rates {',
'\t\t\t\tif oldestAddress == "" || entry.start.Before(oldest) {',
'\t\t\t\t\toldestAddress, oldest = address, entry.start',
'\t\t\t\t}',
'\t\t\t}',
'\t\t\tif oldestAddress != "" {',
'\t\t\t\tdelete(link.rates, oldestAddress)',
'\t\t\t}',
'\t\t}',
'\t}',
'\tlink.rates[host] = rate',
]
lines[start:end+1] = block
p.write_text('\n'.join(lines), encoding='utf-8')
print('rebuilt rate block')
