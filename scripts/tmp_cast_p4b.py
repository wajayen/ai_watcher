import io
p='pubspec.yaml'
s=io.open(p,encoding='utf-8').read()
old='version: 0.7.42+60042'
assert s.count(old)==1
s=s.replace(old,'version: 0.7.43+60043',1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('bumped to 0.7.43')
