import io
p='lib/player_screen.dart'
s=io.open(p,encoding='utf-8').read()
old_gate="""    if (!_preloadEnabled ||
        !_foreground ||
        widget.localOnly ||
        _plan?.local == true ||
        _loading ||"""
new_gate="""    if (!_preloadEnabled ||
        !_foreground ||
        widget.localOnly ||
        _loading ||"""
assert old_gate in s
s=s.replace(old_gate,new_gate,1)
old_trig="""    final duration = state.duration.inMilliseconds;
    final position = state.position.inMilliseconds;
    if (duration <= 0 ||
        position < 2000 ||
        duration - position > 45000 ||
        state.buffer.inMilliseconds - position < 5000) {
      return;
    }"""
new_trig="""    final duration = state.duration.inMilliseconds;
    final position = state.position.inMilliseconds;
    final remaining = duration - position;
    if (duration <= 0 || position < 2000 || remaining > 90000) return;
    if (remaining > 12000 && state.buffer.inMilliseconds - position < 5000) {
      return;
    }"""
assert old_trig in s
s=s.replace(old_trig,new_trig,1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
p2='lib/playback_preloader.dart'
s2=io.open(p2,encoding='utf-8').read()
old_retry="_retryAt = _now().add(const Duration(seconds: 30));"
new_retry="_retryAt = _now().add(const Duration(seconds: 10));"
assert old_retry in s2
s2=s2.replace(old_retry,new_retry,1)
io.open(p2,'w',encoding='utf-8',newline='').write(s2)
print('patched ok')
