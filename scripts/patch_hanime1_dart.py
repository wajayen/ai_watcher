import io
p='lib/player_screen.dart'
s=io.open(p,encoding='utf-8').read()
crlf='\r\n' in s
def conv(t): return t.replace('\n','\r\n') if crlf else t
a1='''this.allowOnlineFallback = true,'''
n1='''this.allowOnlineFallback = true,
      this.forceOnline = false,'''
a2='''  final bool allowOnlineFallback;'''
n2='''  final bool allowOnlineFallback;
  final bool forceOnline;'''
a3='''    super.initState();'''
n3='''    super.initState();
    _forceOnline = widget.forceOnline;'''
for a,n in [(a1,n1),(a2,n2),(a3,n3)]:
    assert s.count(conv(a))==1, (a, s.count(conv(a)))
    s=s.replace(conv(a),conv(n),1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('patched player_screen.dart')
