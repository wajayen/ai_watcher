# -*- coding: utf-8 -*-
import io
targets = {
 'lib/lan_playback.dart': [('episodeStreamLabel(\n', 'X')],
 'lib/lan_downloads_panel.dart': [],
 'lib/lan_indexed_downloads_panel.dart': [],
 'lib/lan_file_transfer_button.dart': [],
 'lib/lan_season_transfer_button.dart': [],
 'lib/local_media_screen.dart': [],
 'lib/downloads_screen.dart': [],
 'lib/home_screen.dart': [],
 'lib/media_library.dart': [],
 'lib/media_exports.dart': [],
}
import re
for p in targets:
    t = io.open(p, encoding='utf-8').read()
    print('====', p)
    for m in re.finditer(r'.*(?:episodeStream\w+|集\b|選集).*', t):
        print(m.group(0).strip()[:160])
