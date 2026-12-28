import pathlib
p = pathlib.Path('native/core/app_lan_http.go')
t = p.read_text(encoding='utf-8')
t = t.replace('\t\t\tvar oldest, oldestAddress string\n', '\t\t\tvar oldest time.Time\n\t\t\tvar oldestAddress string\n')
p.write_text(t, encoding='utf-8')
print('fixed oldest type')
