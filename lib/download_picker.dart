import 'package:flutter/material.dart';

import 'models.dart';
import 'download_preferences.dart';
import 'episode_browser.dart';
import 'movie_stream.dart';

class DownloadSelection {
  const DownloadSelection(this.episodes, this.quality);
  final List<Episode> episodes;
  final int quality;
}

class DownloadPicker extends StatefulWidget {
  const DownloadPicker({
    super.key,
    required this.detail,
    this.preferences = const DownloadPreferences(),
  });
  final DramaDetail detail;
  final DownloadPreferences preferences;

  @override
  State<DownloadPicker> createState() => _DownloadPickerState();
}

class _DownloadPickerState extends State<DownloadPicker> {
  late final _selected = widget.detail.episodes
      .where((episode) => widget.preferences.includeVip || !episode.vip)
      .take(500)
      .map((episode) => episode.identity)
      .toSet();
  late int _quality = widget.preferences.quality;

  void _select(Iterable<Episode> episodes) {
    final choices = episodes.toList();
    setState(() {
      _selected.clear();
      _selected.addAll(choices.take(500).map((episode) => episode.identity));
    });
    if (choices.length > 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isMovieDrama(widget.detail.drama)
                ? '已選取前 500 條分流；可清空後依分組選擇其他分流，或從探索頁使用整劇批次下載'
                : '已選取前 500 集；可清空後依分組選擇其他集數，或從探索頁使用整劇批次下載',
          ),
        ),
      );
    }
  }

  void _toggle(Episode episode) {
    if (!_selected.contains(episode.identity) && _selected.length >= 500) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            isMovieDrama(widget.detail.drama)
                ? '一次最多加入 500 條分流，請分批下載'
                : '一次最多加入 500 集，請分批下載',
          ),
        ),
      );
      return;
    }
    setState(() {
      if (!_selected.remove(episode.identity)) _selected.add(episode.identity);
    });
  }

  @override
  Widget build(BuildContext context) {
    final episodes = widget.detail.episodes;
    final hasVip = episodes.any(
      (episode) => episode.vip && _selected.contains(episode.identity),
    );
    return Scaffold(
      appBar: AppBar(
        title: Text(isMovieDrama(widget.detail.drama) ? '下載分流' : '下載選集'),
        actions: [
          TextButton(
            onPressed: () => _select(episodes),
            child: const Text('全選'),
          ),
          PopupMenuButton<String>(
            tooltip: '選擇範圍',
            onSelected: (value) => _select(
              value == 'free'
                  ? episodes.where((e) => !e.vip)
                  : const <Episode>[],
            ),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'clear', child: Text('清空選擇')),
              PopupMenuItem(value: 'free', child: Text('仅非 VIP')),
            ],
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1000),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                  child: Text(
                    widget.detail.drama.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  child: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      const Text('畫質'),
                      DropdownButton<int>(
                        key: const ValueKey('download-quality'),
                        value: _quality,
                        onChanged: (value) =>
                            setState(() => _quality = value ?? 0),
                        items: [
                          const DropdownMenuItem(
                            value: 0,
                            child: Text('自動 · 優先高畫質'),
                          ),
                          for (final quality in [1080, 720, 480])
                            DropdownMenuItem(
                              value: quality,
                              child: Text('${quality}P'),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 18),
                  child: Text(
                    '儲存來源站的原始影片；指定畫質無法使用時會改用可用版本。下載時請保持應用執行。',
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
                if (hasVip)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 0),
                    child: Text(
                      isMovieDrama(widget.detail.drama)
                          ? '已選 VIP 分流可能只能下載試看內容。'
                          : '已選 VIP 集可能只能下載試看內容。',
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.tertiary,
                      ),
                    ),
                  ),
                Expanded(
                  child: EpisodeBrowser(
                    episodes: episodes,
                    category: widget.detail.drama.category,
                    movie: isMovieDrama(widget.detail.drama),
                    selectedNumbers: {
                      for (final episode in episodes)
                        if (_selected.contains(episode.identity))
                          episode.number,
                    },
                    keyPrefix: 'download-episode',
                    onSelected: (index) => _toggle(episodes[index]),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 0, 18, 16),
                  child: FilledButton.icon(
                    key: const ValueKey('enqueue-downloads'),
                    onPressed: _selected.isEmpty
                        ? null
                        : () => Navigator.pop(
                            context,
                            DownloadSelection(
                              episodes
                                  .where(
                                    (episode) =>
                                        _selected.contains(episode.identity),
                                  )
                                  .toList(),
                              _quality,
                            ),
                          ),
                    icon: const Icon(Icons.download_rounded),
                    label: Text(
                      '加入下載 · ${_selected.length} ${isMovieDrama(widget.detail.drama) ? '條分流' : '集'}',
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
