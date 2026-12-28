import pathlib
p = pathlib.Path('native/core/app_lan_http.go')
lines = p.read_text(encoding='utf-8').split('\n')
out = []
for idx, ln in enumerate(lines):
    out.append(ln)
    if 'link.transportCache[address] = transport' in ln and 'link.transportLast' not in '\n'.join(lines[idx+1:idx+3]):
        indent = ln[:len(ln) - len(ln.lstrip())]
        out.append(indent + 'link.transportLast[address] = time.Now();')
    elif ln.strip() == 'delete(link.transportCache, address)':
        indent = ln[:len(ln) - len(ln.lstrip())]
        out.append(indent + 'delete(link.transportLast, address)')
    elif 'if len(link.rates) < 128 || link.rates[host].count > 0 {' in ln:
        indent = ln[:len(ln) - len(ln.lstrip())]
        out.append(indent + 'if len(link.rates) >= 128 {')
        out.append(indent + '\tif _, exists := link.rates[host]; !exists {')
        out.append(indent + '\t\tvar oldest, oldestAddress string')
        out.append(indent + '\t\tfor address, entry := range link.rates {')
        out.append(indent + '\t\t\tif oldestAddress == "" || entry.start.Before(oldest) {')
        out.append(indent + '\t\t\t\toldestAddress, oldest = address, entry.start')
        out.append(indent + '\t\t\t}')
        out.append(indent + '\t\t}')
        out.append(indent + '\t\t}')
        out.append(indent + '\t\tif oldestAddress != "" {')
        out.append(indent + '\t\t\tdelete(link.rates, oldestAddress)')
        out.append(indent + '\t\t}')
        out.append(indent + '\t}')
        out.append(indent + '}')
text = '\n'.join(out)
# 移除舊的 else rate.count = 31 分支
old_branch = '\t\tlink.rates[host] = rate\n\t} else {\n\t\trate.count = 31\n\t}\n'
assert text.count(old_branch) == 1, 'else branch not found'
text = text.replace(old_branch, '\t\tlink.rates[host] = rate\n\t}\n')
# 在限流過期迴圈後插入 transportLast 5 分鐘回收
old_loop = '\tfor address, rate := range link.rates {\n\t\tif now.Sub(rate.start) > time.Minute {\n\t\t\tdelete(link.rates, address)\n\t\t}\n\t}\n'
assert text.count(old_loop) == 1, 'rates loop not found'
text = text.replace(old_loop, old_loop + '\tfor address, last := range link.transportLast {\n\t\tif now.Sub(last) > 5*time.Minute {\n\t\t\tdelete(link.transportLast, address)\n\t\t\tdelete(link.transportCache, address)\n\t\t}\n\t}\n')
p.write_text(text, encoding='utf-8')
print('patched app_lan_http.go')
