import io
p='lib/detail_screen.dart'
s=io.open(p,encoding='utf-8').read()
crlf='\r\n' in s
def conv(t): return t.replace('\n','\r\n') if crlf else t
a1='''onPressed: allowed ? _load : null,
            ),'''
n1='''onPressed: allowed ? _load : null,
            ),
            if (allowed && widget.repository.sourceSearch(drama.source).online)
              IconButton(
                tooltip: '線上預覽播放',
                icon: const Icon(Icons.play_circle_outline),
                onPressed: _previewOnline,
              ),'''
a2='''  Future<void> _play(int index, {bool resume = false}) async {'''
n2='''  Future<void> _previewOnline() async {
    final detail =
        _detail ?? await widget.repository.detailFor(_reader, widget.drama);
    if (!mounted ||
        _profileEpoch != widget.store.profileEpoch ||
        detail.episodes.isEmpty) {
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PlayerScreen(
          detail: detail,
          initialIndex: 0,
          forceOnline: true,
          repository: widget.repository,
          store: widget.store,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _play(int index, {bool resume = false}) async {'''
for a,n in [(a1,n1),(a2,n2)]:
    assert s.count(conv(a))==1, (a, s.count(conv(a)))
    s=s.replace(conv(a),conv(n),1)
io.open(p,'w',encoding='utf-8',newline='').write(s)
print('patched detail_screen.dart')
