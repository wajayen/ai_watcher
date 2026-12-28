# -*- coding: utf-8 -*-
import io
p = 'lib/player_screen.dart'
t = io.open(p, encoding='utf-8').read()
old = 'PlayerControls(\n            player: _player,\n            interactions: _interactions,\n            enabled: !_loading && _error == null,'
new = 'PlayerControls(\n            player: _player,\n            interactions: _interactions,\n            category: widget.detail.drama.category,\n            movie: isMovieDrama(widget.detail.drama),\n            enabled: !_loading && _error == null,'
assert t.count(old) == 1
t = t.replace(old, new)
io.open(p, 'w', encoding='utf-8', newline='').write(t)
print('OK')
