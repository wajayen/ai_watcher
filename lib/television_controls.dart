import 'dart:async';
import 'playback_progress_builder.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';

import 'cast_controller.dart';
import 'models.dart';
import 'episode_focus.dart';
import 'playback_preferences.dart';
import 'playback_buffer.dart';
import 'remote_widgets.dart';
import 'widgets.dart';

class TelevisionControls extends StatefulWidget {
  const TelevisionControls({
    super.key,
    required this.player,
    required this.title,
    required this.enabled,
    required this.onTogglePlayback,
    required this.onSeek,
    required this.onPrevious,
    required this.onNext,
    required this.onEpisodes,
    required this.onSettings,
    required this.onBack,
    this.onPush,
    this.onCast,
    this.castController,
  });
  final Player player;
  final String title;
  final bool enabled;
  final VoidCallback onTogglePlayback;
  final ValueChanged<int> onSeek;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final Future<void> Function() onEpisodes;
  final Future<void> Function() onSettings;
  final VoidCallback onBack;
  final Future<void> Function()? onPush;
  final Future<void> Function()? onCast;
  final CastController? castController;

  @override
  State<TelevisionControls> createState() => _TelevisionControlsState();
}

class _TelevisionControlsState extends State<TelevisionControls> {
  final _surface = FocusNode(debugLabel: 'tv-player-surface');
  final _play = FocusNode(debugLabel: 'tv-player-play');
  final _episodes = FocusNode(debugLabel: 'tv-player-episodes');
  final _settings = FocusNode(debugLabel: 'tv-player-settings');
  final _push = FocusNode(debugLabel: 'tv-player-push');
  final _cast = FocusNode(debugLabel: 'tv-player-cast');
  final _progress = FocusNode(debugLabel: 'tv-player-progress');
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Timer? _hideTimer;
  Timer? _seekTimer;
  bool _visible = true;
  bool _panelOpen = false;
  bool _seekHint = false;

  @override
  void initState() {
    super.initState();
    for (final stream in [
      widget.player.stream.playing,
      widget.player.stream.buffering,
    ]) {
      _subscriptions.add(
        stream.listen((_) {
          if (!mounted) return;
          setState(() {});
        }),
      );
    }
    _subscriptions.add(
      widget.player.stream.playing.listen((playing) {
        if (!mounted || !widget.enabled || _panelOpen) return;
        if (playing) {
          _scheduleHide();
        } else {
          _show();
        }
      }),
    );
    widget.castController?.addListener(_castChanged);
    if (widget.enabled) _show();
  }

  Object? _castVisual;
  void _castChanged() {
    final cast = widget.castController;
    final visual = (
      cast?.isCasting == true,
      cast?.isPlaying == true,
      cast?.isBuffering == true,
    );
    if (visual == _castVisual) return;
    _castVisual = visual;
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant TelevisionControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled && !oldWidget.enabled) {
      _show();
    } else if (!widget.enabled) {
      _hideTimer?.cancel();
    }
  }

  void _focus(FocusNode node) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          widget.enabled &&
          !_panelOpen &&
          node.context != null &&
          (ModalRoute.of(context)?.isCurrent ?? true)) {
        node.requestFocus();
      }
    });
  }

  void _show() {
    final needsFocus =
        !_visible || !_surface.hasFocus || _surface.hasPrimaryFocus;
    if (!_visible) setState(() => _visible = true);
    if (needsFocus) _focus(_play);
    _scheduleHide();
  }

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!widget.enabled || _panelOpen) return;
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted &&
          widget.enabled &&
          !_panelOpen &&
          (widget.castController?.isCasting == true
              ? widget.castController!.isPlaying
              : widget.player.state.playing)) {
        setState(() => _visible = false);
        if (_surface.hasFocus) _focus(_surface);
      }
    });
  }

  void _seek(int seconds) {
    widget.onSeek(seconds);
    setState(() => _seekHint = true);
    _seekTimer?.cancel();
    _seekTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _seekHint = false);
    });
    _scheduleHide();
  }

  Future<void> _openPanel(
    Future<void> Function() action,
    FocusNode returnFocus,
  ) async {
    if (_panelOpen) return;
    _panelOpen = true;
    _hideTimer?.cancel();
    try {
      await action();
    } finally {
      if (mounted) {
        _panelOpen = false;
        if (widget.enabled) {
          setState(() => _visible = true);
          _focus(returnFocus);
          _scheduleHide();
        }
      }
    }
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (!widget.enabled ||
        _panelOpen ||
        (event is! KeyDownEvent && event is! KeyRepeatEvent)) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    _scheduleHide();
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) widget.onBack();
    } else if (key == LogicalKeyboardKey.mediaPlayPause ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        widget.onTogglePlayback();
        _show();
      }
    } else if (key == LogicalKeyboardKey.mediaPlay ||
        key == LogicalKeyboardKey.mediaPause) {
      if (event is KeyDownEvent &&
          (widget.castController?.isCasting == true
                  ? widget.castController!.isPlaying
                  : widget.player.state.playing) !=
              (key == LogicalKeyboardKey.mediaPlay)) {
        widget.onTogglePlayback();
        _show();
      }
    } else if (key == LogicalKeyboardKey.mediaTrackNext) {
      if (event is KeyDownEvent) widget.onNext?.call();
    } else if (key == LogicalKeyboardKey.mediaTrackPrevious) {
      if (event is KeyDownEvent) widget.onPrevious?.call();
    } else if ((!_visible || _progress.hasFocus) &&
        key == LogicalKeyboardKey.arrowLeft) {
      _seek(-10);
    } else if ((!_visible || _progress.hasFocus) &&
        key == LogicalKeyboardKey.arrowRight) {
      _seek(10);
    } else if ((!_visible || _surface.hasPrimaryFocus) &&
        [
          LogicalKeyboardKey.arrowUp,
          LogicalKeyboardKey.arrowDown,
          LogicalKeyboardKey.select,
          LogicalKeyboardKey.enter,
          LogicalKeyboardKey.numpadEnter,
          LogicalKeyboardKey.gameButtonA,
        ].contains(key)) {
      _show();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _seekTimer?.cancel();
    widget.castController?.removeListener(_castChanged);
    for (final subscription in _subscriptions) {
      subscription.cancel();
    }
    for (final node in [
      _surface,
      _play,
      _episodes,
      _settings,
      _progress,
      _push,
      _cast,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.player.state;
    final casting = widget.castController?.isCasting == true;
    final remote = widget.castController;
    final playing = casting ? remote!.isPlaying : state.playing;
    final buffering = casting ? remote!.isBuffering : state.buffering;
    return ExcludeFocus(
      excluding: !widget.enabled,
      child: Focus(
        focusNode: _surface,
        onKeyEvent: _key,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? _show : null,
          child: Stack(
            fit: StackFit.expand,
            children: [
              if (buffering && widget.enabled)
                const Center(child: CircularProgressIndicator()),
              if (_seekHint && !_visible)
                Center(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Colors.black87,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.all(20),
                      child: PlaybackProgressBuilder(
                        player: widget.player,
                        castController: widget.castController,
                        enabled: widget.enabled,
                        builder: (context, duration, position, buffered) => Text(
                          '${formatPosition(position)} / ${formatPosition(duration)}',
                          style: const TextStyle(fontSize: 26),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_visible && widget.enabled) ...[
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Color(0xCC000000),
                        Colors.transparent,
                        Color(0xEE000000),
                      ],
                      stops: [0, .4, 1],
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 24,
                  right: 24,
                  child: Row(
                    children: [
                      RemoteButton(
                        key: const ValueKey('tv-player-back'),
                        label: '返回',
                        icon: Icons.arrow_back_rounded,
                        onPressed: widget.onBack,
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        child: Text(
                          widget.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 28,
                  right: 28,
                  bottom: 18,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      RemoteTarget(
                        key: const ValueKey('tv-progress'),
                        label: '播放進度，左右鍵快轉或倒轉十秒',
                        focusNode: _progress,
                        onPressed: widget.onTogglePlayback,
                        child: PlaybackProgressBuilder(
                          player: widget.player,
                          castController: widget.castController,
                          enabled: widget.enabled,
                          builder: (context, duration, position, buffered) =>
                              Column(
                                children: [
                                  Stack(
                                    children: [
                                      LinearProgressIndicator(
                                        value: duration > 0
                                            ? (buffered / duration).clamp(0, 1)
                                            : 0,
                                        minHeight: 5,
                                        color: Colors.white38,
                                        backgroundColor: Colors.white24,
                                      ),
                                      LinearProgressIndicator(
                                        value: duration > 0
                                            ? (position / duration).clamp(0, 1)
                                            : 0,
                                        minHeight: 5,
                                        backgroundColor: Colors.transparent,
                                      ),
                                    ],
                                  ),
                                  if (!casting)
                                    PlaybackBufferStatus(
                                      player: widget.player,
                                      enabled: widget.enabled,
                                    ),
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Text(
                                        '${formatPosition(position)} / ${formatPosition(duration)}',
                                        style: const TextStyle(fontSize: 16),
                                      ),
                                      const Spacer(),
                                      const Text(
                                        '左右快轉 · 確認鍵暫停',
                                        style: TextStyle(
                                          fontSize: 14,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            RemoteButton(
                              key: const ValueKey('tv-previous'),
                              label: '上一集',
                              icon: Icons.skip_previous_rounded,
                              onPressed: widget.onPrevious,
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-play-pause'),
                              label: playing ? '暫停' : '播放',
                              icon: playing
                                  ? Icons.pause_rounded
                                  : Icons.play_arrow_rounded,
                              focusNode: _play,
                              onPressed: () {
                                widget.onTogglePlayback();
                                _scheduleHide();
                              },
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-next'),
                              label: '下一集',
                              icon: Icons.skip_next_rounded,
                              onPressed: widget.onNext,
                            ),
                            RemoteButton(
                              key: const ValueKey('tv-episodes'),
                              label: '選集',
                              icon: Icons.grid_view_rounded,
                              focusNode: _episodes,
                              onPressed: () =>
                                  _openPanel(widget.onEpisodes, _episodes),
                            ),
                            if (widget.onPush != null)
                              RemoteButton(
                                key: const ValueKey('tv-lan-push'),
                                label: '推送',
                                icon: Icons.send_to_mobile_rounded,
                                focusNode: _push,
                                onPressed: () =>
                                    _openPanel(widget.onPush!, _push),
                              ),
                            if (widget.onCast != null)
                              RemoteButton(
                                key: const ValueKey('tv-cast'),
                                label: '投放到電視',
                                icon: Icons.cast_rounded,
                                focusNode: _cast,
                                onPressed: () =>
                                    _openPanel(widget.onCast!, _cast),
                              ),
                            RemoteButton(
                              key: const ValueKey('tv-settings'),
                              label: '播放設定',
                              icon: Icons.tune_rounded,
                              focusNode: _settings,
                              onPressed: () =>
                                  _openPanel(widget.onSettings, _settings),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        '控制列隱藏後：左右鍵快轉 10 秒，上下鍵或確認鍵顯示控制列',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class TelevisionEpisodeDialog extends StatelessWidget {
  const TelevisionEpisodeDialog({
    super.key,
    required this.episodes,
    required this.currentIndex,
  });
  final List<Episode> episodes;
  final int currentIndex;

  @override
  Widget build(BuildContext context) {
    final keys = episodeFocusKeys(episodes);
    return AlertDialog(
      title: Text('選集 · 共 ${episodes.length} 集'),
      content: SizedBox(
        width: 700,
        height: MediaQuery.sizeOf(context).height * .55,
        child: LayoutBuilder(
          builder: (context, constraints) => RemoteGrid(
            itemKeys: keys,
            columns: ((constraints.maxWidth - 12) / 96).floor().clamp(1, 8),
            itemExtent: 64,
            initialIndex: currentIndex,
            autofocus: true,
            padding: const EdgeInsets.all(6),
            itemBuilder: (_, index, node, onFocus) => RemoteEpisodeButton(
              key: ValueKey('tv-select-episode-${keys[index]}'),
              number: episodes[index].number,
              vip: episodes[index].vip,
              current: index == currentIndex,
              focusNode: node,
              onFocus: onFocus,
              onPressed: () => Navigator.pop(context, index),
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('返回播放'),
        ),
      ],
    );
  }
}

class TelevisionPlaybackSetting {
  const TelevisionPlaybackSetting({
    this.speed,
    this.quality,
    this.autoAdvance,
    this.danmaku,
    this.preload,
  });
  final double? speed;
  final int? quality;
  final bool? autoAdvance;
  final bool? danmaku;
  final bool? preload;
}

class TelevisionSettingsDialog extends StatelessWidget {
  const TelevisionSettingsDialog({
    super.key,
    required this.speed,
    required this.quality,
    required this.qualities,
    required this.favorite,
    required this.onFavorite,
    this.autoAdvance = true,
    this.danmaku = true,
    this.showDanmaku = false,
    this.danmakuStatus = '',
    this.onRetryDanmaku,
    this.preload = true,
    this.preloadStatus = '',
    this.onTracks,
  });
  final double speed;
  final int quality;
  final List<int> qualities;
  final bool favorite;
  final VoidCallback onFavorite;
  final bool autoAdvance;
  final bool danmaku;
  final bool showDanmaku;
  final String danmakuStatus;
  final VoidCallback? onRetryDanmaku;
  final bool preload;
  final String preloadStatus;
  final VoidCallback? onTracks;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('播放設定'),
    content: SizedBox(
      width: 640,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (onTracks != null)
              RemoteButton(
                key: const ValueKey('tv-tracks'),
                label: '音軌與字幕',
                onPressed: onTracks,
              ),
            const Text('倍速', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in playbackSpeeds)
                  RemoteButton(
                    key: ValueKey('tv-speed-$value'),
                    label: '${value}x',
                    autofocus: value == speed,
                    selected: value == speed,
                    onPressed: () => Navigator.pop(
                      context,
                      TelevisionPlaybackSetting(speed: value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            const Text('清晰度', style: TextStyle(fontSize: 18)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final value in [
                  0,
                  ...qualities.where((value) => value > 0).toSet(),
                ])
                  RemoteButton(
                    key: ValueKey('tv-quality-$value'),
                    label: value == 0 ? '自動（優先高畫質）' : '${value}P',
                    selected: value == quality,
                    onPressed: () => Navigator.pop(
                      context,
                      TelevisionPlaybackSetting(quality: value),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 20),
            if (showDanmaku) ...[
              RemoteButton(
                key: const ValueKey('tv-danmaku-enabled'),
                label: danmaku ? '彈幕：開' : '彈幕：關',
                onPressed: () => Navigator.pop(
                  context,
                  TelevisionPlaybackSetting(danmaku: !danmaku),
                ),
              ),
              const SizedBox(height: 8),
              Text(danmakuStatus, style: const TextStyle(fontSize: 14)),
              if (onRetryDanmaku != null)
                RemoteButton(
                  key: const ValueKey('tv-danmaku-retry'),
                  label: '重试弹幕',
                  onPressed: onRetryDanmaku,
                ),
              const SizedBox(height: 20),
            ],
            RemoteButton(
              key: const ValueKey('tv-auto-advance'),
              label: autoAdvance ? '自動連播：開' : '自動連播：關',
              onPressed: () => Navigator.pop(
                context,
                TelevisionPlaybackSetting(autoAdvance: !autoAdvance),
              ),
            ),
            const SizedBox(height: 16),
            RemoteButton(
              key: const ValueKey('tv-preload-enabled'),
              label: preload ? '下一集預先載入：開' : '下一集預先載入：關',
              onPressed: () => Navigator.pop(
                context,
                TelevisionPlaybackSetting(preload: !preload),
              ),
            ),
            const SizedBox(height: 8),
            Text(preloadStatus, style: const TextStyle(fontSize: 14)),
            const SizedBox(height: 20),
            RemoteButton(
              label: favorite ? '取消追劇' : '加入追劇',
              icon: favorite
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
              onPressed: () {
                onFavorite();
                Navigator.pop(context);
              },
            ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('返回播放'),
      ),
    ],
  );
}
