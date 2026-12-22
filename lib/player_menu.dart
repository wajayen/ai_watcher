import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'models.dart';
import 'episode_browser.dart';
import 'playback_preferences.dart';
import 'skip_preferences.dart';

enum PlayerMenuSection { episodes, speed, quality, settings, skip }

class PlayerMenu extends StatefulWidget {
  const PlayerMenu({
    super.key,
    required this.section,
    required this.episodes,
    required this.currentIndex,
    required this.preferences,
    required this.qualities,
    required this.actualQuality,
    required this.local,
    required this.favorite,
    required this.mobile,
    required this.onEpisode,
    required this.onPreferences,
    required this.onFavorite,
    this.showDanmaku = false,
    this.danmakuStatus = '',
    this.onRetryDanmaku,
    this.skipPlan = const EpisodeSkipPlan(),
    this.currentPosition = 0,
    this.durationSeconds = 0,
    this.onSkipMark,
    this.onSkipAuto,
    this.onSkipClear,
    this.preloadStatus = '',
    this.onTracks,
  });

  final PlayerMenuSection section;
  final List<Episode> episodes;
  final int currentIndex;
  final PlaybackPreferences preferences;
  final List<int> qualities;
  final int actualQuality;
  final bool local;
  final bool favorite;
  final bool mobile;
  final bool showDanmaku;
  final String danmakuStatus;
  final VoidCallback? onRetryDanmaku;
  final EpisodeSkipPlan skipPlan;
  final double currentPosition;
  final double durationSeconds;
  final ValueChanged<SkipTarget>? onSkipMark;
  final ValueChanged<bool>? onSkipAuto;
  final Future<void> Function()? onSkipClear;
  final String preloadStatus;
  final VoidCallback? onTracks;
  final ValueChanged<int> onEpisode;
  final Future<void> Function(PlaybackPreferences) onPreferences;
  final Future<void> Function() onFavorite;

  @override
  State<PlayerMenu> createState() => _PlayerMenuState();
}

class _PlayerMenuState extends State<PlayerMenu> {
  static String _formatTime(double seconds) {
    final total = seconds.round();
    return '${(total ~/ 60).toString().padLeft(2, '0')}:${(total % 60).toString().padLeft(2, '0')}';
  }

  bool _busy = false;
  String? _error;

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } catch (_) {
      if (mounted) setState(() => _error = '無法儲存設定，請檢查儲存空間後重試。');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final landscape = size.width > size.height;
    final title = switch (widget.section) {
      PlayerMenuSection.episodes => '選集 · 共 ${widget.episodes.length} 集',
      PlayerMenuSection.speed => '播放倍速',
      PlayerMenuSection.quality => '清晰度',
      PlayerMenuSection.settings => '播放設定',
      PlayerMenuSection.skip => '跳過片頭片尾',
    };
    return Dialog(
      key: const ValueKey('player-menu'),
      alignment: landscape ? Alignment.centerRight : Alignment.bottomCenter,
      insetPadding: const EdgeInsets.all(12),
      backgroundColor: const Color(0xFF191A20),
      child: SizedBox(
        width: landscape ? math.min(440, size.width * .6) : 600,
        height: landscape ? size.height : size.height * .72,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  IconButton(
                    tooltip: '關閉選單',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),
            if (_busy) const LinearProgressIndicator(minHeight: 2),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                child: Text(
                  _error!,
                  style: const TextStyle(color: Color(0xFFFFB4A8)),
                ),
              ),
            Expanded(
              child: widget.section == PlayerMenuSection.episodes
                  ? PlayerEpisodeGrid(
                      episodes: widget.episodes,
                      currentIndex: widget.currentIndex,
                      keyPrefix: 'menu-episode',
                      onSelected: widget.onEpisode,
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                      child: _settings(),
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _settings() {
    final preferences = widget.preferences;
    final all = widget.section == PlayerMenuSection.settings;
    final qualities = {
      0,
      ...widget.qualities.where((quality) => quality > 0),
    }.toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (all || widget.section == PlayerMenuSection.speed) ...[
          const Text('倍速'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final speed in playbackSpeeds)
                ChoiceChip(
                  key: ValueKey('menu-speed-$speed'),
                  label: Text('${speed}x'),
                  selected: speed == preferences.speed,
                  onSelected: _busy
                      ? null
                      : (_) => _run(
                          () => widget.onPreferences(
                            preferences.copyWith(speed: speed),
                          ),
                        ),
                ),
            ],
          ),
          const SizedBox(height: 20),
        ],
        if (all || widget.section == PlayerMenuSection.quality) ...[
          const Text('畫質'),
          const SizedBox(height: 8),
          Text(
            widget.local
                ? '本集正在播放本機原始畫質，畫質偏好會套用於後續線上播放。'
                : widget.actualQuality > 0
                ? '目前播放 ${widget.actualQuality}P'
                : '使用來源站可用畫質',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final quality in qualities)
                ChoiceChip(
                  key: ValueKey('menu-quality-$quality'),
                  label: Text(quality == 0 ? '自動（優先高畫質）' : '${quality}P'),
                  selected: quality == preferences.quality,
                  onSelected: _busy
                      ? null
                      : (_) => _run(
                          () => widget.onPreferences(
                            preferences.copyWith(quality: quality),
                          ),
                        ),
                ),
            ],
          ),
          if (!qualities.contains(preferences.quality))
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(
                '已儲存 ${preferences.quality}P 偏好，本集暫無此畫質。',
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
            ),
          const SizedBox(height: 20),
        ],
        if (all && widget.showDanmaku) ...[
          SwitchListTile.adaptive(
            key: const ValueKey('player-danmaku-enabled'),
            contentPadding: EdgeInsets.zero,
            title: const Text('彈幕'),
            subtitle: Text(widget.danmakuStatus),
            value: preferences.danmaku,
            onChanged: _busy
                ? null
                : (value) => _run(
                    () => widget.onPreferences(
                      preferences.copyWith(danmaku: value),
                    ),
                  ),
          ),
          if (widget.onRetryDanmaku != null)
            TextButton.icon(
              key: const ValueKey('player-danmaku-retry'),
              onPressed: _busy ? null : widget.onRetryDanmaku,
              icon: const Icon(Icons.refresh_rounded),
              label: const Text('重試彈幕'),
            ),
          const SizedBox(height: 8),
        ],
        if (widget.section == PlayerMenuSection.skip) ...[
          SwitchListTile.adaptive(
            key: const ValueKey('player-skip-auto'),
            contentPadding: EdgeInsets.zero,
            title: const Text('Auto skip intro and outro'),
            subtitle: const Text(
              'When playback enters a marked interval, jump directly to the end point.',
            ),
            value: widget.skipPlan.auto,
            onChanged: _busy ? null : widget.onSkipAuto,
          ),
          const SizedBox(height: 12),
          const Text('Mark at current position'),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final target in SkipTarget.values)
                OutlinedButton(
                  key: ValueKey('menu-skip-${target.name}'),
                  onPressed: _busy || widget.durationSeconds <= 0
                      ? null
                      : () => _run(() async => widget.onSkipMark!(target)),
                  child: Text(switch (target) {
                    SkipTarget.introStart => 'Intro start',
                    SkipTarget.introEnd => 'Intro end',
                    SkipTarget.outroStart => 'Outro start',
                    SkipTarget.outroEnd => 'Outro end',
                  }),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            widget.skipPlan.hasIntro || widget.skipPlan.hasOutro
                ? 'Intro ${_formatTime(widget.skipPlan.introStart ?? 0)}–${_formatTime(widget.skipPlan.introEnd ?? 0)} · Outro ${_formatTime(widget.skipPlan.outroStart ?? 0)}–${_formatTime(widget.skipPlan.outroEnd ?? 0)}'
                : 'No marks yet. Play to the intro or outro, then mark the start and end points.',
            style: const TextStyle(fontSize: 13, color: Colors.white70),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('menu-skip-clear'),
            onPressed: _busy ? null : () => _run(widget.onSkipClear!),
            icon: const Icon(Icons.delete_outline_rounded),
            label: const Text('Clear all skip marks'),
          ),
          const SizedBox(height: 20),
        ],
        if (all) ...[
          if (widget.onTracks != null)
            OutlinedButton.icon(
              key: const ValueKey('player-tracks'),
              onPressed: widget.onTracks,
              icon: const Icon(Icons.subtitles),
              label: const Text('音軌與字幕'),
            ),
          SwitchListTile.adaptive(
            key: const ValueKey('player-preload-enabled'),
            contentPadding: EdgeInsets.zero,
            title: const Text('下一集預先載入'),
            subtitle: Text(
              widget.local ? '本機播放不會預先取得網路影片' : widget.preloadStatus,
            ),
            value: preferences.preload,
            onChanged: _busy
                ? null
                : (value) => _run(
                    () => widget.onPreferences(
                      preferences.copyWith(preload: value),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          SwitchListTile.adaptive(
            key: const ValueKey('player-auto-advance'),
            contentPadding: EdgeInsets.zero,
            title: const Text('自動連播'),
            subtitle: const Text('關閉後，播放結束時會停留在目前分集'),
            value: preferences.autoAdvance,
            onChanged: _busy
                ? null
                : (value) => _run(
                    () => widget.onPreferences(
                      preferences.copyWith(autoAdvance: value),
                    ),
                  ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            key: const ValueKey('player-favorite'),
            onPressed: _busy ? null : () => _run(widget.onFavorite),
            icon: Icon(
              widget.favorite
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
            ),
            label: Text(widget.favorite ? '取消追劇' : '加入追劇'),
          ),
          const SizedBox(height: 20),
          Text(
            widget.mobile
                ? '上下滑動切換分集；長按畫面暫時加速至 3 倍，放開後恢復。直向畫面輕點可暫停，橫向畫面輕點可顯示控制項；連點兩下可播放或暫停。'
                : '空白鍵：播放／暫停\n左右鍵：倒轉／快轉 5 秒\n長按右鍵或畫面：暫時加速至 3 倍\n上下鍵：音量 ±5%，M：靜音\nF、F11、Ctrl+F：全螢幕\nEsc：先關閉選單，再退出全螢幕',
            style: const TextStyle(
              fontSize: 13,
              color: Colors.white70,
              height: 1.6,
            ),
          ),
        ],
      ],
    );
  }
}

class PlayerEpisodeGrid extends StatelessWidget {
  const PlayerEpisodeGrid({
    super.key,
    required this.episodes,
    required this.currentIndex,
    required this.onSelected,
    this.keyPrefix = 'play-episode',
  });
  final List<Episode> episodes;
  final int currentIndex;
  final ValueChanged<int> onSelected;
  final String keyPrefix;
  @override
  Widget build(BuildContext context) => EpisodeBrowser(
    episodes: episodes,
    currentNumber: episodes.isEmpty
        ? null
        : episodes[currentIndex.clamp(0, episodes.length - 1)].number,
    onSelected: onSelected,
    keyPrefix: keyPrefix,
  );
}
