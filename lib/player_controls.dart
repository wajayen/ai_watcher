import 'dart:async';
import 'playback_progress_builder.dart';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';

import 'cast_controller.dart';
import 'player_interactions.dart';
import 'movie_stream.dart';
import 'playback_buffer.dart';
import 'widgets.dart';
import 'lan_screen.dart';

class PlayerControls extends StatefulWidget {
  const PlayerControls({
    super.key,
    required this.player,
    required this.interactions,
    required this.enabled,
    required this.fullscreen,
    required this.onFullscreen,
    required this.onPrevious,
    required this.onNext,
    required this.title,
    required this.onTogglePlayback,
    required this.onEpisodes,
    required this.onSettings,
    required this.onSpeed,
    required this.onQuality,
    required this.speed,
    required this.qualityLabel,
    required this.onFocusSurface,
    this.swipeEnabled = false,
    this.panelOpen = false,
    this.onSeek,
    this.onPush,
    this.onCast,
    this.castController,
    this.category = '',
    this.movie = false,
  });

  final Player player;
  final PlayerInteractions interactions;
  final bool enabled;
  final bool fullscreen;
  final VoidCallback onFullscreen;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final String title;
  final VoidCallback onTogglePlayback;
  final Future<void> Function() onEpisodes;
  final Future<void> Function() onSettings;
  final Future<void> Function() onSpeed;
  final Future<void> Function() onQuality;
  final double speed;
  final String qualityLabel;
  final VoidCallback onFocusSurface;
  final bool swipeEnabled;
  final bool panelOpen;
  final Future<void> Function(Duration)? onSeek;
  final Future<void> Function()? onPush;
  final Future<void> Function()? onCast;
  final CastController? castController;
  final String category;
  final bool movie;

  @override
  State<PlayerControls> createState() => _PlayerControlsState();
}

class _PlayerControlsState extends State<PlayerControls> {
  final List<StreamSubscription<dynamic>> _subscriptions = [];
  Timer? _hideTimer;
  bool _visible = true;
  double? _seekValue;

  @override
  void initState() {
    super.initState();
    for (final stream in [
      widget.player.stream.playing,
      widget.player.stream.buffering,
      widget.player.stream.volume,
    ]) {
      _subscriptions.add(
        stream.listen((_) {
          if (mounted) setState(() {});
        }),
      );
    }
    _subscriptions.add(widget.player.stream.playing.listen((_) => _show()));
    widget.interactions.addListener(_interactionChanged);
    widget.castController?.addListener(_castChanged);
    _scheduleHide();
  }

  @override
  void didUpdateWidget(PlayerControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled ||
        widget.panelOpen != oldWidget.panelOpen ||
        widget.fullscreen != oldWidget.fullscreen) {
      _seekValue = null;
      _visible = true;
      _scheduleHide();
    }
  }

  void _interactionChanged() {
    if (mounted && widget.interactions.feedback.isNotEmpty) _show();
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

  void _scheduleHide() {
    _hideTimer?.cancel();
    if (!widget.enabled ||
        widget.panelOpen ||
        !(widget.castController?.isCasting == true
            ? widget.castController!.isPlaying
            : widget.player.state.playing) ||
        _seekValue != null) {
      return;
    }
    _hideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted &&
          widget.enabled &&
          !widget.panelOpen &&
          (widget.castController?.isCasting == true
              ? widget.castController!.isPlaying
              : widget.player.state.playing) &&
          !(widget.castController?.isCasting == true
              ? widget.castController!.isBuffering
              : widget.player.state.buffering) &&
          !widget.interactions.boosting &&
          _seekValue == null) {
        setState(() => _visible = false);
      }
    });
  }

  void _show() {
    if (!mounted) return;
    if (!_visible) setState(() => _visible = true);
    _scheduleHide();
  }

  void _tap() {
    if (widget.interactions.suppressTap) return;
    widget.onFocusSurface();
    if (widget.swipeEnabled &&
        MediaQuery.orientationOf(context) == Orientation.portrait &&
        widget.enabled) {
      widget.onTogglePlayback();
      _show();
    } else {
      setState(() => _visible = !_visible);
      _scheduleHide();
    }
  }

  Future<void> _panel(Future<void> Function() open) async {
    _hideTimer?.cancel();
    widget.interactions.cancel();
    await open();
    _show();
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    widget.interactions.removeListener(_interactionChanged);
    widget.castController?.removeListener(_castChanged);
    for (final subscription in _subscriptions) {
      subscription.cancel();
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
    final visible = _visible || !playing || buffering || widget.panelOpen;
    return MouseRegion(
      onHover: (_) => _show(),
      cursor: visible ? SystemMouseCursors.basic : SystemMouseCursors.none,
      child: LayoutBuilder(
        builder: (context, constraints) => Stack(
          fit: StackFit.expand,
          children: [
            Listener(
              key: const ValueKey('player-gesture-surface'),
              behavior: HitTestBehavior.opaque,
              onPointerDown: (event) {
                widget.onFocusSurface();
                widget.interactions.pointerDown(
                  event,
                  swipeEnabled: widget.swipeEnabled,
                  height: constraints.maxHeight,
                  width: constraints.maxWidth,
                );
              },
              onPointerMove: (event) {
                widget.interactions.pointerMove(event);
                _show();
              },
              onPointerUp: widget.interactions.pointerUp,
              onPointerCancel: widget.interactions.pointerCancel,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _tap,
                onDoubleTap: () {
                  if (!widget.enabled || widget.interactions.suppressTap) {
                    return;
                  }
                  widget.onTogglePlayback();
                  _show();
                },
              ),
            ),
            if (buffering && widget.enabled)
              const IgnorePointer(
                child: Center(child: CircularProgressIndicator()),
              ),
            IgnorePointer(
              ignoring: !visible,
              child: ExcludeFocus(
                excluding: !visible,
                child: AnimatedOpacity(
                  opacity: visible ? 1 : 0,
                  duration: const Duration(milliseconds: 180),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Color(0x99000000),
                                Colors.transparent,
                                Color(0xDD000000),
                              ],
                              stops: [0, .45, 1],
                            ),
                          ),
                        ),
                      ),
                      SafeArea(
                        top: widget.fullscreen,
                        bottom: widget.fullscreen,
                        minimum: const EdgeInsets.symmetric(horizontal: 8),
                        child: Stack(
                          children: [
                            Align(
                              alignment: Alignment.topCenter,
                              child: Row(
                                children: [
                                  if (widget.fullscreen)
                                    IconButton(
                                      tooltip: '退出全屏',
                                      onPressed: widget.onFullscreen,
                                      icon: const Icon(
                                        Icons.arrow_back_rounded,
                                      ),
                                    ),
                                  Expanded(
                                    child: Text(
                                      widget.title,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  if (widget.onCast != null)
                                    IconButton(
                                      key: const ValueKey('player-cast'),
                                      tooltip: '投放到電視',
                                      onPressed: widget.enabled
                                          ? () => _panel(widget.onCast!)
                                          : null,
                                      icon: const Icon(Icons.cast_rounded),
                                    ),
                                  if (widget.fullscreen &&
                                      widget.onPush != null)
                                    LanPushButton(
                                      key: const ValueKey(
                                        'fullscreen-lan-push',
                                      ),
                                      onPressed: widget.enabled
                                          ? () => _panel(widget.onPush!)
                                          : null,
                                    ),
                                  IconButton(
                                    key: const ValueKey('player-settings'),
                                    tooltip: '播放設定',
                                    onPressed: () => _panel(widget.onSettings),
                                    icon: const Icon(Icons.tune_rounded),
                                  ),
                                ],
                              ),
                            ),
                            if (!buffering &&
                                widget.enabled &&
                                constraints.maxHeight >=
                                    (widget.fullscreen ? 420 : 300))
                              Center(
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      tooltip: episodeStreamStepLabel(
                                        widget.category,
                                        previous: true,
                                        movie: widget.movie,
                                      ),
                                      onPressed: widget.onPrevious,
                                      icon: const Icon(
                                        Icons.skip_previous_rounded,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    IconButton.filledTonal(
                                      tooltip: playing ? '暫停' : '播放',
                                      iconSize: 38,
                                      onPressed: () {
                                        widget.onTogglePlayback();
                                        _show();
                                      },
                                      icon: Icon(
                                        playing
                                            ? Icons.pause_rounded
                                            : Icons.play_arrow_rounded,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    IconButton(
                                      tooltip: episodeStreamStepLabel(
                                        widget.category,
                                        previous: false,
                                        movie: widget.movie,
                                      ),
                                      onPressed: widget.onNext,
                                      icon: const Icon(Icons.skip_next_rounded),
                                    ),
                                  ],
                                ),
                              ),
                            Align(
                              alignment: Alignment.bottomCenter,
                              child: PlaybackProgressBuilder(
                                player: widget.player,
                                castController: widget.castController,
                                enabled: widget.enabled && visible,
                                builder:
                                    (
                                      context,
                                      duration,
                                      position,
                                      buffered,
                                    ) => Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        SliderTheme(
                                          data: SliderTheme.of(
                                            context,
                                          ).copyWith(trackHeight: 3),
                                          child: Slider(
                                            key: const ValueKey(
                                              'player-progress',
                                            ),
                                            value: (_seekValue ?? position)
                                                .clamp(
                                                  0,
                                                  duration > 0 ? duration : 1,
                                                ),
                                            max: duration > 0 ? duration : 1,
                                            secondaryTrackValue: buffered.clamp(
                                              0,
                                              duration > 0 ? duration : 1,
                                            ),
                                            semanticFormatterCallback:
                                                formatPosition,
                                            onChangeStart:
                                                widget.enabled && duration > 0
                                                ? (_) {
                                                    widget.interactions
                                                        .cancel();
                                                    _hideTimer?.cancel();
                                                  }
                                                : null,
                                            onChanged:
                                                !widget.enabled || duration <= 0
                                                ? null
                                                : (value) {
                                                    _hideTimer?.cancel();
                                                    setState(
                                                      () => _seekValue = value,
                                                    );
                                                  },
                                            onChangeEnd: (value) {
                                              if (widget.enabled &&
                                                  duration > 0) {
                                                (widget.onSeek ??
                                                    (casting
                                                        ? remote!.seek
                                                        : widget.player.seek))(
                                                  Duration(
                                                    milliseconds: (value * 1000)
                                                        .round(),
                                                  ),
                                                );
                                              }
                                              setState(() => _seekValue = null);
                                              _show();
                                            },
                                          ),
                                        ),
                                        if (!casting &&
                                            constraints.maxHeight >= 240)
                                          PlaybackBufferStatus(
                                            player: widget.player,
                                            enabled: widget.enabled && visible,
                                          ),
                                        Row(
                                          children: [
                                            if (constraints.maxHeight <
                                                (widget.fullscreen ? 420 : 300))
                                              IconButton(
                                                tooltip: playing ? '暫停' : '播放',
                                                onPressed: widget.enabled
                                                    ? widget.onTogglePlayback
                                                    : null,
                                                icon: Icon(
                                                  playing
                                                      ? Icons.pause_rounded
                                                      : Icons
                                                            .play_arrow_rounded,
                                                ),
                                              ),
                                            Expanded(
                                              child: Text(
                                                '${formatPosition(_seekValue ?? position)} / ${formatPosition(duration)}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                  fontSize: 12,
                                                ),
                                              ),
                                            ),
                                            if (!widget.swipeEnabled)
                                              IconButton(
                                                tooltip: state.volume == 0
                                                    ? '取消静音'
                                                    : '静音',
                                                onPressed: widget.enabled
                                                    ? widget
                                                          .interactions
                                                          .toggleMute
                                                    : null,
                                                icon: Icon(
                                                  state.volume == 0
                                                      ? Icons.volume_off_rounded
                                                      : Icons.volume_up_rounded,
                                                ),
                                              ),
                                            IconButton(
                                              tooltip: widget.fullscreen
                                                  ? '退出全屏'
                                                  : '旋轉與全螢幕',
                                              onPressed: widget.onFullscreen,
                                              icon: Icon(
                                                widget.fullscreen
                                                    ? Icons
                                                          .fullscreen_exit_rounded
                                                    : Icons.fullscreen_rounded,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (widget.fullscreen &&
                                            constraints.maxHeight >= 240)
                                          SingleChildScrollView(
                                            scrollDirection: Axis.horizontal,
                                            child: Row(
                                              children: [
                                                TextButton(
                                                  key: const ValueKey(
                                                    'player-speed',
                                                  ),
                                                  onPressed: () =>
                                                      _panel(widget.onSpeed),
                                                  child: Text(
                                                    '${widget.speed}x',
                                                  ),
                                                ),
                                                TextButton(
                                                  key: const ValueKey(
                                                    'player-quality',
                                                  ),
                                                  onPressed: () =>
                                                      _panel(widget.onQuality),
                                                  child: Text(
                                                    widget.qualityLabel,
                                                  ),
                                                ),
                                                TextButton.icon(
                                                  key: const ValueKey(
                                                    'player-episodes',
                                                  ),
                                                  onPressed: () =>
                                                      _panel(widget.onEpisodes),
                                                  icon: const Icon(
                                                    Icons.grid_view_rounded,
                                                    size: 18,
                                                  ),
                                                  label: Text(
                                                    widget.movie ? '分流' : '選集',
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                      ],
                                    ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            AnimatedBuilder(
              animation: widget.interactions,
              builder: (context, _) {
                final feedback = widget.interactions.feedback;
                if (feedback.isEmpty) return const SizedBox.shrink();
                return IgnorePointer(
                  child: Align(
                    alignment: const Alignment(0, -.5),
                    child: Container(
                      margin: const EdgeInsets.all(16),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black87,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(feedback, textAlign: TextAlign.center),
                    ),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}
