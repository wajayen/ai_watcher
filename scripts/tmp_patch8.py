# -*- coding: utf-8 -*-
import io
def rep(p, old, new, count=1):
    t = io.open(p, encoding='utf-8').read()
    n = t.count(old)
    assert n == count, (p, old[:70], n, count)
    io.open(p, 'w', encoding='utf-8', newline='').write(t.replace(old, new))
    print('OK', p, old[:40])

rep('lib/lan_playback.dart',
    "'title': episodeStreamLabel(\n            pending.intent.drama.category,\n            pending.intent.episode,\n          ),",
    "'title': episodeStreamLabel(\n            pending.intent.drama.category,\n            pending.intent.episode,\n            movie: isMovieDrama(pending.intent.drama),\n          ),")
rep('lib/lan_downloads_panel.dart',
    'episodeStreamLabel(\n                            job.drama.category,\n                            job.episode.number,\n                          ),',
    'episodeStreamLabel(\n                            job.drama.category,\n                            job.episode.number,\n                            movie: isMovieDrama(job.drama),\n                          ),')
rep('lib/lan_indexed_downloads_panel.dart',
    'episodeStreamLabel(\n                              title.drama.category,\n                              job.episode.number,\n                            ),',
    'episodeStreamLabel(\n                              title.drama.category,\n                              job.episode.number,\n                              movie: isMovieDrama(title.drama),\n                            ),')
rep('lib/lan_file_transfer_button.dart',
    "${episodeStreamLabel(job.drama.category, job.episode.number)}",
    "${episodeStreamLabel(job.drama.category, job.episode.number, movie: isMovieDrama(job.drama))}")
rep('lib/lan_file_transfer_button.dart',
    "${episodeStreamLabel(widget.job.drama.category, widget.job.episode.number)}",
    "${episodeStreamLabel(widget.job.drama.category, widget.job.episode.number, movie: isMovieDrama(widget.job.drama))}")
rep('lib/lan_season_transfer_button.dart',
    "${episodeStreamLabel(widget.drama.category, job.episode.number)}",
    "${episodeStreamLabel(widget.drama.category, job.episode.number, movie: isMovieDrama(widget.drama))}")
rep('lib/lan_season_transfer_button.dart',
    "${episodeStreamLabel(entry.job.drama.category, entry.job.episode.number)}",
    "${episodeStreamLabel(entry.job.drama.category, entry.job.episode.number, movie: isMovieDrama(entry.job.drama))}")
rep('lib/local_media_screen.dart',
    ': episodeStreamLabel(item.drama.category, item.episodes.first),',
    ': episodeStreamLabel(item.drama.category, item.episodes.first, movie: isMovieDrama(item.drama)),')
rep('lib/local_media_screen.dart',
    "${episodeStreamRange(item.drama.category, item.episodes.first, item.episodes.last)}",
    "${episodeStreamRange(item.drama.category, item.episodes.first, item.episodes.last, movie: isMovieDrama(item.drama))}")
rep('lib/local_media_screen.dart',
    ': episodeStreamLabel(item.drama.category, item.episodes.first)} · ${storageSize(item.bytes)}',
    ': episodeStreamLabel(item.drama.category, item.episodes.first, movie: isMovieDrama(item.drama))} · ${storageSize(item.bytes)}')
rep('lib/downloads_screen.dart',
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number)}',",
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number, movie: isMovieDrama(job.drama))}',")
rep('lib/downloads_screen.dart',
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number)} · ${job.stateLabel}',",
    "'${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number, movie: isMovieDrama(job.drama))} · ${job.stateLabel}',")
rep('lib/downloads_screen.dart',
    "'${episodeStreamLabel(job.drama.category, job.episode.number)}${job.episode.vip ? ' · VIP' : ''}',",
    "'${episodeStreamLabel(job.drama.category, job.episode.number, movie: isMovieDrama(job.drama))}${job.episode.vip ? ' · VIP' : ''}',")
print('done')
