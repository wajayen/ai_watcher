import pathlib, sys
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('lib/lan_controller.dart')
t = p.read_text(encoding='utf-8')
a = 'if (visible is List) store.applyLanVisibleSources(lanSources(visible));'
b = 'if (visible is List) store.applyLanVisibleSources(lanSources(visible).toList());'
print('visible 替換次數:', t.count(a))
t = t.replace(a, b)
c = "{'drama': lanCompactDrama(lanDrama(body['drama']).toJson()).toJson()}"
d = "{'drama': lanCompactDrama(lanDrama(body['drama'])).toJson()}"
print('drama 替換次數:', t.count(c))
t = t.replace(c, d)
p.write_text(t, encoding='utf-8')
