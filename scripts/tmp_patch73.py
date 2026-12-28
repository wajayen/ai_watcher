import pathlib
p = pathlib.Path('native/core/app_lan_http.go')
lines = p.read_text(encoding='utf-8').split('\n')
idx = next(i for i, ln in enumerate(lines) if ln.strip() == 'link.rates[host] = rate')
assert lines[idx+1].strip() == '}', 'unexpected next line'
del lines[idx+1]
p.write_text('\n'.join(lines), encoding='utf-8')
print('removed stray brace')
