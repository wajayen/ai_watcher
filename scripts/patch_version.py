import io
p='pubspec.yaml'
s=io.open(p,encoding='utf-8').read()
old='version: 0.6.85'
assert s.count(old)==1
s=s.replace(old,'version: 0.6.86',1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('bumped to 0.6.86')
