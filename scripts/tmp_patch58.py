import io
p='lib/player_screen.dart'
s=io.open(p,encoding='utf-8').read()
old_cast="""      final remaining = cast.duration - cast.position;
      if ((cast.duration > Duration.zero &&
              remaining > const Duration(seconds: 90)) ||
          (cast.duration <= Duration.zero &&
              cast.position < const Duration(seconds: 30))) {
        return;
      }"""
new_cast="""      final remaining = cast.duration - cast.position;
      if ((cast.duration > Duration.zero &&
              remaining > const Duration(seconds: 90)) ||
          (cast.duration <= Duration.zero &&
              cast.position < const Duration(seconds: 30))) {
        return;
      }
      if (cast.duration >= const Duration(seconds: 600)) {
        _preloader.clear();
        return;
      }"""
assert old_cast in s
s=s.replace(old_cast,new_cast,1)
old_local="""    final remaining = duration - position;
    if (duration <= 0 || position < 2000 || remaining > 90000) return;"""
new_local="""    final remaining = duration - position;
    if (duration <= 0 || position < 2000 || remaining > 90000) return;
    if (duration >= 600000) return;"""
assert old_local in s
s=s.replace(old_local,new_local,1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('patched ok')
