import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'movie_stream.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:window_manager/window_manager.dart';

import 'app_layout.dart';
import 'app_shutdown.dart';
import 'app_diagnostics.dart';
import 'app_theme.dart';
import 'cast_controller.dart';
import 'cast_dialog.dart';
import 'cast_playback_coordinator.dart';
import 'core_bridge.dart';
import 'local_store.dart';
import 'models.dart';
import 'playback_controller.dart';
import 'playback_completion_policy.dart';
import 'playback_preloader.dart';
import 'playback_recovery.dart';
import 'playback_event_coordinator.dart';
import 'playback_preferences.dart';
import 'skip_preferences.dart';
import 'player_controls.dart';
import 'player_interactions.dart';
import 'player_menu.dart';
import 'player_tracks.dart';
import 'player_lifecycle.dart';
import 'playback_track_preferences.dart';
import 'subtitle_appearance.dart';
import 'subtitle_timing.dart';
import 'subtitle_search.dart';
import 'player_video_viewport.dart';
import 'television_controls.dart';
import 'sources_screen.dart';
import 'lan_controller.dart';
import 'lan_screen.dart';

bool isPlaybackForegroundState(
  AppLifecycleState state,
  TargetPlatform platform,
) {
  if (state == AppLifecycleState.resumed) return true;
  if (state == AppLifecycleState.inactive &&
      platform != TargetPlatform.android &&
      platform != TargetPlatform.iOS) {
    return true;
  }
  return false;
}

bool shouldPauseOnLifecycleState(
  AppLifecycleState state,
  TargetPlatform platform,
) {
  if (state == AppLifecycleState.paused) return true;
  if (state == AppLifecycleState.inactive) {
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }
  return false;
}

class PlayerScreen extends StatefulWidget {
  const PlayerScreen({
    super.key,
    required this.detail,
    required this.initialIndex,
    required this.repository,
    required this.store,
    this.initialPosition = 0,
    this.localOnly = false,
    this.allowOnlineFallback = true,
    this.forceOnline = false,
    this.mediaId,
    this.playerFactory,
    this.videoBuilder,
    this.handoff,
  });
  final DramaDetail detail;
  final int initialIndex;
  final double initialPosition;
  final bool localOnly;
  final bool allowOnlineFallback;
  final bool forceOnline;
  final String? mediaId;
  final AppRepository repository;
  final LocalStore store;
  final LanIncomingPlayback? handoff;
  @visibleForTesting
  final Player Function()? playerFactory;
  @visibleForTesting
  final Widget Function(Widget controls)? videoBuilder;
  @override
  State<PlayerScreen> createState() => _PlayerScreenState();
}

class _PlayerScreenState extends State<PlayerScreen>
    with WidgetsBindingObserver {
  late final Player _player;
  late final VideoController? _video;
  late final PlaybackController _playback;
  late final CastPlaybackCoordinator _castPlayback;
  PlaybackPreloader get _preloader => _playback.preloader;
  bool _preloadEnabled = true;
  int _seekSequence = 0;
  late final PlayerInteractions _interactions;
  final _playerFocus = FocusNode(debugLabel: 'player-surface');
  final _videoPaneKey = GlobalKey();
  final _menuRevision = ValueNotifier<int>(0);
  late final PlaybackEventCoordinator _events;
  Object _lanIdentity = Object();
  bool _handoffOwned = true;
  double? _lanFirstPosition;
  String? _savedProgressKey;
  final _health = PlaybackHealth();
  Timer? _saveTimer;
  Timer? _healthTimer;
  Timer? _errorTimer;
  int get _index => _playback.state.index;
  late final int _profileEpoch;
  int get _openedIndex => _playback.state.openedIndex;
  int _requestedQuality = 0;
  bool get _loading => _playback.state.loading;
  bool _forceOnline = false;
  bool get _localFailure => _playback.state.localFailure;
  bool _fullscreen = false;
  bool _automaticFullscreenSuppressed = false;
  bool _panelOpen = false;
  bool _autoAdvance = true;
  bool? _systemFullscreen;
  Orientation? _lastOrientation;
  bool get _closed => _playback.closed;
  bool _acceptErrors = false;
  bool _reachedReady = false;
  bool _foreground = true;
  bool _playIntent = true;
  bool _pendingError = false;
  String get _loadingMessage => _playback.state.message;
  String? get _error => _playback.state.error;
  String? _saveWarning;
  PlaybackPlan? get _plan => _playback.plan;
  double _speed = 1;
  double _aspectRatio = 9 / 16;
  double _resumePosition = 0;
  EpisodeSkipPlan? _skipPlan;
  final _resumeGuard = PlaybackResumeGuard();
  bool _rotating = false;
  bool _television = false;
  bool get _mobile =>
      !_television &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);
  PlaybackPreferences get _preferences => PlaybackPreferences(
    speed: _speed,
    quality: _requestedQuality,
    autoAdvance: _autoAdvance,
    preload: _preloadEnabled,
  );
  String get _qualityLabel => _plan?.local == true
      ? '本機原畫'
      : _plan != null &&
            _plan!.quality > 0 &&
            _plan!.quality != _requestedQuality &&
            _requestedQuality > 0
      ? '${_plan!.quality}P（偏好 ${_requestedQuality}P）'
      : _requestedQuality == 0
      ? '自動'
      : '${_requestedQuality}P';
  double get _currentPosition => CastController.current.isCasting
      ? CastController.current.position.inMilliseconds / 1000
      : _resumeGuard.target != null ||
            _loading ||
            _pendingError ||
            _error != null
      ? _resumePosition
      : _openedIndex == _index && _player.state.position.inMilliseconds > 0
      ? _player.state.position.inMilliseconds / 1000
      : _resumePosition;

  @override
  void initState() {
    super.initState();
    _forceOnline = widget.forceOnline;
    ShutdownCoordinator.current.register(
      this,
      10,
      _shutdownPlayer,
      label: '正在保存進度並停止播放',
    );
    WidgetsBinding.instance.addObserver(this);
    _profileEpoch = widget.handoff?.profileEpoch ?? widget.store.profileEpoch;
    DramaSkipStore.load(widget.detail.drama.id).then((plan) {
      if (mounted && !_closed) setState(() => _skipPlan = plan);
    });
    final preferences = widget.store.playbackPreferences;
    _speed = preferences.speed;
    _requestedQuality = preferences.quality;
    _autoAdvance = preferences.autoAdvance;
    _preloadEnabled = preferences.preload;
    _castPlayback = CastPlaybackCoordinator(
      widget.repository,
      CastController.current,
    );
    CastController.current.addListener(_castPlaybackChanged);
    widget.store.addListener(_accessChanged);
    _player =
        widget.playerFactory?.call() ??
        Player(
          configuration: const PlayerConfiguration(
            bufferSize: 32 * 1024 * 1024,
          ),
        );
    _video = widget.videoBuilder == null ? VideoController(_player) : null;
    _playback = PlaybackController(
      repository: widget.repository,
      player: _player,
      detail: widget.detail,
      initialIndex: widget.initialIndex,
      isAllowed: () =>
          mounted &&
          widget.store.profileEpoch == _profileEpoch &&
          !widget.store.locked,
      onPlanReady: _preloadedEpisodeReady,
      isPlanInUse: (plan) =>
          CastController.current.isTransmuxPreparedFor(plan.session),
    )..addListener(_playbackChanged);
    _interactions = PlayerInteractions(
      player: _player,
      available: () =>
          !_closed &&
          widget.store.profileEpoch == _profileEpoch &&
          !_loading &&
          _error == null &&
          _foreground &&
          !_panelOpen,
      baseSpeed: () => _speed,
      onTogglePlayback: _togglePlayback,
      onSeek: _seekTo,
      onFullscreen: _rotate,
      onEpisode: (direction) {
        final next = _index + direction;
        if (next < 0) {
          return episodeStreamBoundaryLabel(
            widget.detail.drama.category,
            movie: isMovieDrama(widget.detail.drama),
            first: true,
          );
        }
        if (next >= widget.detail.episodes.length) {
          return episodeStreamBoundaryLabel(
            widget.detail.drama.category,
            movie: isMovieDrama(widget.detail.drama),
            first: false,
          );
        }
        unawaited(_play(next));
        return episodeStreamLabel(
          widget.detail.drama.category,
          movie: isMovieDrama(widget.detail.drama),
          widget.detail.episodes[next].number,
        );
      },
    );
    _playerFocus.addListener(() {
      if (!_playerFocus.hasPrimaryFocus && !_closed) _interactions.cancel();
    });
    _events = PlaybackEventCoordinator(
      player: _player,
      castCompleted: CastController.current.mediaCompleted,
      onError: _onPlayerError,
      onCompleted: _onPlayerCompleted,
      onCastCompleted: _onCastCompleted,
      onPosition: _onPlayerPosition,
      onStateChanged: _onPlayerStateChanged,
      onVideoDimensions: _onVideoDimensions,
    );
    _saveTimer = Timer.periodic(
      const Duration(seconds: 5),
      (_) => _saveProgress(),
    );
    _healthTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_closed &&
          _acceptErrors &&
          !_loading &&
          _error == null &&
          _health.stalled(
            position: _player.state.position,
            playing: _player.state.playing && _playIntent,
            foreground: _foreground,
            now: DateTime.now(),
          )) {
        unawaited(_recover());
      }
    });
    final handoff = widget.handoff;
    if (handoff != null) {
      handoff.consumed = true;
      handoff.stop = () async {
        if (_handoffOwned && !_closed) await _stopForLan();
      };
    }
    if (_profileEpoch != widget.store.profileEpoch ||
        handoff?.cancelled == true) {
      handoff?.fail('接收用戶已變更，推送已取消');
      if (handoff != null) {
        unawaited(widget.repository.release(handoff.plan.session));
      }
      _playback.fail('播放接收已取消');
    } else {
      _play(
        _index,
        position: widget.initialPosition,
        handoffPlan: handoff?.plan,
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed) {
        widget.repository.catalogUpdates.publish(
          widget.repository.catalogUpdates.current(widget.detail.drama),
          retryCover: true,
        );
      }
    });
  }

  void _accessChanged() {
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch || widget.store.locked)) {
      _preloader.clear();
      _handoffOwned = false;
      _playIntent = false;
      widget.handoff?.fail('接收端用戶已變更');
      unawaited(_player.pause());
    }
    if (!_closed &&
        (widget.store.profileEpoch != _profileEpoch ||
            widget.store.locked ||
            !widget.store.allowsSource('hongguo'))) {}
  }

  void _onPlayerError(String error) {
    AppDiagnostics.record(
      'player_error',
      source: widget.detail.drama.source,
      episode: widget.detail.episodes[_index].number,
      message: error,
    );
    if (!_closed && _acceptErrors && mounted && error.trim().isNotEmpty) {
      _queueRecovery();
    }
  }

  void _onPlayerCompleted(bool completed) {
    final duration = _player.state.duration;
    final savedPosition = Duration(
      milliseconds: (_resumePosition * 1000).round(),
    );
    final action = const PlaybackCompletionPolicy().local(
      completed: completed,
      loading: _loading,
      closed: _closed,
      acceptsErrors: _acceptErrors,
      hasError: _error != null,
      autoAdvance: _autoAdvance,
      foreground: _foreground,
      panelOpen: _panelOpen,
      episodeIndex: _index,
      episodeCount: widget.detail.episodes.length,
      position: _player.state.position,
      savedPosition: savedPosition,
      duration: duration,
    );
    switch (action) {
      case PlaybackCompletionAction.ignore:
        return;
      case PlaybackCompletionAction.recover:
        _queueRecovery();
        return;
      case PlaybackCompletionAction.advance:
        unawaited(_play(_index + 1));
        return;
      case PlaybackCompletionAction.finish:
        _playIntent = false;
        _interactions.cancel();
        unawaited(_player.pause());
        unawaited(_saveProgress(flush: true));
    }
  }

  void _onCastCompleted() {
    final action = const PlaybackCompletionPolicy().cast(
      closed: _closed || !mounted,
      autoAdvance: _autoAdvance,
      panelOpen: _panelOpen,
      episodeIndex: _index,
      episodeCount: widget.detail.episodes.length,
    );
    switch (action) {
      case PlaybackCompletionAction.ignore:
        return;
      case PlaybackCompletionAction.advance:
        unawaited(_play(_index + 1));
        return;
      case PlaybackCompletionAction.recover:
        return;
      case PlaybackCompletionAction.finish:
        unawaited(_saveProgress(flush: true));
    }
  }

  Future<void> _correctResume(Duration target) async {
    final ticket = _playback.generation;
    final seek = ++_seekSequence;
    try {
      await _player.seek(target);
    } catch (_) {
      if (!_closed &&
          _playback.isCurrent(ticket) &&
          seek == _seekSequence &&
          _resumeGuard.target != null) {
        _resumeGuard.begin(Duration.zero);
        _notice('無法回到原播放位置，請手動跳轉。');
      }
    }
  }

  void _onPlayerPosition(Duration position) {
    if (!_closed &&
        !_loading &&
        _error == null &&
        _openedIndex == _index &&
        position > Duration.zero &&
        !CastController.current.isCasting) {
      final correction = _resumeGuard.observe(position, _player.state.duration);
      if (correction != null) {
        unawaited(_correctResume(correction));
      } else if (_resumeGuard.target == null &&
          (!_pendingError ||
              position.inMilliseconds / 1000 >= _resumePosition)) {
        _resumePosition = position.inMilliseconds / 1000;
      }
    }
    _syncPreload();
    _acknowledgeHandoff();
    _applySkip(position);
  }

  void _applySkip(Duration position) {
    if (_closed || _loading || _error != null || _openedIndex != _index) return;
    if (CastController.current.isCasting || _skipPlan == null) return;
    final duration = _player.state.duration.inMilliseconds;
    if (duration <= 0) return;
    final decision = decideSkip(
      _skipPlan!,
      position.inMilliseconds / 1000,
      duration / 1000,
    );
    if (decision != null) {
      unawaited(_seekTo(Duration(seconds: decision.targetSeconds.round())));
    }
  }

  void _onPlayerStateChanged() {
    _syncPreload();
    _acknowledgeHandoff();
  }

  void _onVideoDimensions(int width, int height) {
    AppDiagnostics.record(
      'video_ready',
      source: widget.detail.drama.source,
      episode: widget.detail.episodes[_index].number,
      message: '${width}x$height',
    );
    if (mounted && !_closed) {
      setState(() => _aspectRatio = width / height);
      _scheduleSystemUi();
    }
  }

  void _attachLanPlayback() {
    LanController.current?.attachPlayback(
      LanPlaybackHost(
        identity: _lanIdentity,
        title:
            '${widget.detail.drama.title} · ${episodeStreamLabel(widget.detail.drama.category, widget.detail.episodes[_index].number, movie: isMovieDrama(widget.detail.drama))}',
        stop: _stopForLan,
      ),
    );
  }

  void _acknowledgeHandoff() {
    final handoff = widget.handoff;
    if (!_handoffOwned ||
        handoff == null ||
        handoff.cancelled ||
        handoff.started.isCompleted ||
        _closed ||
        _loading ||
        _error != null ||
        _openedIndex != _index ||
        _index != widget.initialIndex ||
        widget.store.profileEpoch != _profileEpoch) {
      return;
    }
    final state = _player.state;
    final position = state.position.inMilliseconds / 1000;
    final duration = state.duration.inMilliseconds / 1000;
    if (duration > 0 && handoff.position > duration + 2) {
      handoff.fail('續播位置超過接收端分集長度');
      return;
    }
    if (!state.playing ||
        state.buffering ||
        (state.width ?? 0) <= 0 ||
        position < handoff.position - .5 ||
        position > handoff.position + 20) {
      return;
    }
    _lanFirstPosition ??= position;
    if (position >= _lanFirstPosition! + .15) handoff.acknowledge(position);
  }

  Future<void> _stopForLan() async {
    final generation = _playback.generation;
    await _playback.serialize(() async {
      if (_closed ||
          !_playback.isCurrent(generation) ||
          widget.store.profileEpoch != _profileEpoch) {
        return;
      }
      _playIntent = false;
      _interactions.cancel();
      _health.reset();
      await _player.pause();
      await _saveProgress(flush: true);
    });
  }

  Future<void> _pushToDevice() async {
    final link = LanController.current;
    if (link == null ||
        _panelOpen ||
        _closed ||
        _loading ||
        _error != null ||
        widget.mediaId != null) {
      return;
    }
    final generation = _playback.generation;
    final index = _index;
    bool current() =>
        mounted &&
        !_closed &&
        _playback.isCurrent(generation) &&
        index == _index &&
        widget.store.profileEpoch == _profileEpoch;
    _interactions.cancel();
    setState(() => _panelOpen = true);
    try {
      await showLanPush(
        context,
        link,
        snapshot: () => LanPlaybackIntent(
          drama: widget.detail.drama,
          episodeID: widget.detail.episodes[index].id,
          episode: widget.detail.episodes[index].number,
          position: _currentPosition,
        ),
        stillCurrent: current,
        onAccepted: () async {
          if (!current()) throw StateError('本機播放内容已變更');
          await _stopForLan();
          if (!current()) throw StateError('本機播放内容已變更');
        },
      );
    } catch (error) {
      if (mounted && !_closed) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    } finally {
      if (mounted && !_closed) setState(() => _panelOpen = false);
    }
  }

  Future<void> _castToDevice() async {
    final plan = _plan;
    if (plan == null || _closed || _loading || _error != null) return;
    if (!plan.local &&
        !widget.repository
            .sourceCapabilities(widget.detail.drama.source)
            .casting) {
      return;
    }
    final generation = _playback.generation;
    final index = _index;
    await showCastDialog(
      context,
      controller: CastController.current,
      onCast: (device) => _playback.serialize(() async {
        bool current() =>
            mounted &&
            !_closed &&
            _playback.isCurrent(generation) &&
            _profileEpoch == widget.store.profileEpoch &&
            !widget.store.locked &&
            index == _index &&
            identical(_plan, plan);
        if (!current()) throw StateError('播放內容已變更，請重新開啟投放');
        final castPlan = await _castPlayback.play(
          isCurrent: current,
          tracks: _trackPreferences.forPlan(
            plan,
            widget.detail.drama,
            widget.detail.episodes[index],
          ),
          device: device,
          plan: plan,
          drama: widget.detail.drama,
          episode: widget.detail.episodes[index],
          position: Duration(milliseconds: (_currentPosition * 1000).round()),
          fallbackDuration: _player.state.duration,
        );
        if (!await _playback.acceptCast(generation, plan, castPlan)) return;
        _playIntent = false;
        await _player.pause();
        if (_playback.isCurrent(generation) && index == _index) {
          _notice(
            castPlan.local
                ? '已使用本機影片投放到 ${device.name}'
                : '已投放到 ${device.name}',
          );
        }
      }),
    );
  }

  void _syncPreload() {
    if (_closed) return;
    final cast = CastController.current;
    if (cast.isCasting && cast.device != null) {
      if (!_preloadEnabled ||
          widget.localOnly ||
          _error != null ||
          widget.store.profileEpoch != _profileEpoch ||
          widget.store.locked ||
          _index + 1 >= widget.detail.episodes.length) {
        _preloader.clear();
        return;
      }
      if (_loading || _openedIndex != _index) return;
      if (!cast.isPlaying) return;
      final remaining = cast.duration - cast.position;
      if ((cast.duration > Duration.zero &&
              remaining > const Duration(seconds: 90)) ||
          (cast.duration <= Duration.zero &&
              cast.position < const Duration(seconds: 30))) {
        return;
      }
      if (cast.duration >= const Duration(seconds: 600)) {
        _preloader.clear();
        return;
      }
      _preloader.prepareEpisodes(
        widget.detail.drama,
        widget.detail.episodes.skip(_index + 1).take(3).toList(),
        quality: _requestedQuality,
        online: _forceOnline,
        immediate: true,
        refreshBefore: const Duration(seconds: 30),
      );
      final nextEpisode = widget.detail.episodes[_index + 1];
      final nextPlan = _preloader.peek(
        widget.detail.drama,
        nextEpisode,
        quality: _requestedQuality,
        online: _forceOnline,
      );
      if (nextPlan != null) unawaited(cast.prepareNext(nextPlan));
      return;
    }
    if (!_preloadEnabled ||
        !_foreground ||
        widget.localOnly ||
        _loading ||
        _error != null ||
        _openedIndex != _index ||
        widget.store.profileEpoch != _profileEpoch ||
        widget.store.locked ||
        _index + 1 >= widget.detail.episodes.length) {
      _preloader.clear();
      return;
    }
    final state = _player.state;
    if (!state.playing || state.buffering || !_playIntent) {
      _preloader.pause();
      return;
    }
    final duration = state.duration.inMilliseconds;
    final position = state.position.inMilliseconds;
    final remaining = duration - position;
    if (duration <= 0 || position < 2000 || remaining > 90000) return;
    if (duration >= 600000) return;
    if (remaining > 12000 && state.buffer.inMilliseconds - position < 5000) {
      return;
    }
    _preloader.prepare(
      widget.detail.drama,
      widget.detail.episodes[_index + 1],
      quality: _requestedQuality,
    );
  }

  void _castPlaybackChanged() => _syncPreload();

  void _preloadedEpisodeReady(Episode episode, PlaybackPlan plan) {
    final cast = CastController.current;
    if (_closed ||
        !cast.isCasting ||
        _index + 1 >= widget.detail.episodes.length ||
        widget.detail.episodes[_index + 1].number != episode.number) {
      return;
    }
    unawaited(cast.prepareNext(plan));
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _television = AppLayout.isTelevision(context);
    final orientation = MediaQuery.orientationOf(context);
    if (_lastOrientation != null && _lastOrientation != orientation) {
      _automaticFullscreenSuppressed = false;
      _interactions.cancel();
    }
    _lastOrientation = orientation;
    _scheduleSystemUi();
  }

  void _scheduleSystemUi() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed || (!_mobile && !_television)) return;
      final fullscreen = _showFullscreen;
      if (_systemFullscreen == fullscreen) return;
      _systemFullscreen = fullscreen;
      unawaited(
        SystemChrome.setEnabledSystemUIMode(
          fullscreen ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
        ),
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _foreground = isPlaybackForegroundState(state, defaultTargetPlatform);
    _syncPreload();
    _health.reset();
    if (!_foreground) _interactions.cancel();
    if (shouldPauseOnLifecycleState(state, defaultTargetPlatform)) {
      _playIntent = false;
      _player.pause();
      _saveProgress(flush: true);
    }
    if (_foreground && _pendingError) {
      _queueRecovery();
    }
  }

  void _queueRecovery() {
    if (_closed || !_acceptErrors || _error != null) {
      return;
    }
    _pendingError = true;
    if (!_foreground || (_errorTimer?.isActive ?? false)) {
      return;
    }
    final ticket = _playback.generation;
    final position = _player.state.position;
    _errorTimer = Timer(const Duration(milliseconds: 900), () {
      if (_closed ||
          !_playback.isCurrent(ticket) ||
          !_foreground ||
          !_acceptErrors) {
        return;
      }
      final state = _player.state;
      if (state.playing &&
          !state.buffering &&
          (state.width ?? 0) > 0 &&
          state.position > position + const Duration(milliseconds: 300) &&
          state.position.inMilliseconds / 1000 >= _resumePosition) {
        _pendingError = false;
        return;
      }
      unawaited(_recover());
    });
  }

  Future<void> _recover() async {
    final current = _plan;
    if (_closed ||
        !_acceptErrors ||
        !_foreground ||
        current == null ||
        _error != null) {
      return;
    }
    _acceptErrors = false;
    _errorTimer?.cancel();
    final position = _currentPosition;
    _pendingError = false;
    final action = _playback.recoveryAction();
    if (action == PlaybackRecoveryAction.stop) {
      if (current.local &&
          !widget.localOnly &&
          widget.allowOnlineFallback &&
          _reachedReady &&
          _index + 1 < widget.detail.episodes.length) {
        _forceOnline = true;
        await _retry();
        return;
      }
      _resumePosition = position;
      final ticket = _playback.generation;
      try {
        await _playback.stopAndRelease(_saveProgress);
      } catch (_) {}
      if (mounted && !_closed && _playback.isCurrent(ticket)) {
        _playback.fail(
          current.local
              ? widget.allowOnlineFallback
                    ? '本機影片讀取失敗，請重試或重新下載；也可以手動改為線上播放。'
                    : '本機成品讀取失敗，請重試或重新產生。'
              : '自動恢復失敗，請檢查網路後重試，也可切換分集或選擇其他畫質。',
          local: current.local,
        );
      }
      return;
    }
    await _play(_index, position: position, recoveryAction: action);
  }

  void _togglePlayback() {
    if (_closed || _loading || _error != null) return;
    _handoffOwned = false;
    widget.handoff?.fail('接收端已操作播放');
    _interactions.cancel();
    if (CastController.current.isCasting) {
      _playIntent = !CastController.current.isPlaying;
      unawaited(
        (_playIntent
                ? CastController.current.play()
                : CastController.current.pause())
            .catchError((Object error) => _notice('投放控制失敗：$error')),
      );
      return;
    }
    _playIntent = !_player.state.playing;
    _health.reset();
    if (_playIntent && _player.state.completed) {
      unawaited(_play(_index));
      return;
    }
    unawaited(_player.playOrPause());
    if (!_playIntent) unawaited(_saveProgress(flush: true));
  }

  WatchEntry? _shutdownProgress;
  int? _shutdownProgressIndex;
  Future<void> _saveProgress({bool flush = false, bool strict = false}) async {
    final openedIndex =
        (strict ? _shutdownProgressIndex : null) ?? _openedIndex;
    if (openedIndex < 0 || widget.store.profileEpoch != _profileEpoch) {
      return;
    }
    final position =
        (strict ? _shutdownProgress?.position : null) ??
        (CastController.current.isCasting
            ? CastController.current.position.inMilliseconds / 1000
            : openedIndex == _index &&
                  (_resumeGuard.target != null ||
                      _pendingError ||
                      _error != null)
            ? _resumePosition
            : _player.state.position.inMilliseconds / 1000);
    final duration =
        (strict ? _shutdownProgress?.duration : null) ??
        (CastController.current.isCasting
            ? CastController.current.duration.inMilliseconds / 1000
            : _player.state.duration.inMilliseconds / 1000);
    if (position < .1) {
      return;
    }
    final store = widget.store;
    final progressKey =
        '${widget.mediaId ?? widget.detail.drama.id}:$openedIndex:$position:$duration';
    if (_savedProgressKey == progressKey && _saveWarning == null) {
      if (flush && widget.mediaId == null) LanController.current?.flush();
      return;
    }
    final entry =
        (strict ? _shutdownProgress : null) ??
        WatchEntry(
          drama: widget.repository.catalogUpdates.current(widget.detail.drama),
          episode: widget.detail.episodes[openedIndex].number,
          episodeId: widget.detail.episodes[openedIndex].id,
          sequenceOrder: widget.detail.episodes[openedIndex].sequenceOrder,
          sequenceCount: widget.detail.episodes[openedIndex].sequenceCount,
          sequenceRevision:
              widget.detail.episodes[openedIndex].sequenceRevision,
          position: position,
          duration: duration,
          updatedAt: DateTime.now(),
        );
    if (strict) {
      _shutdownProgress = entry;
      _shutdownProgressIndex = openedIndex;
    }
    try {
      await Future<void>.value();
      if (store.profileEpoch != _profileEpoch) return;
      if (widget.mediaId == null) {
        await store.saveWatch(entry);
        if (flush) LanController.current?.flush();
      } else {
        await store.saveMediaWatch(widget.mediaId!, entry);
      }
      _savedProgressKey = progressKey;
      if (strict) _shutdownProgress = null;
      if (mounted && !_closed && _saveWarning != null) {
        setState(() => _saveWarning = null);
      }
    } catch (_) {
      if (mounted && !_closed && _saveWarning == null) {
        setState(() => _saveWarning = '觀看進度尚未儲存，請檢查儲存空間後重試。');
      }
      if (strict) rethrow;
    }
  }

  void _playbackChanged() {
    _acceptErrors =
        _playback.state.phase == PlaybackPhase.opening ||
        _playback.state.phase == PlaybackPhase.ready;
    if (_playback.state.phase == PlaybackPhase.ready) {
      _reachedReady = true;
    }
    if (mounted && !_closed) setState(() {});
  }

  Future<void> _play(
    int index, {
    double position = 0,
    PlaybackRecoveryAction? recoveryAction,
    bool playWhenReady = true,
    PlaybackPlan? handoffPlan,
  }) async {
    if (_closed ||
        widget.store.profileEpoch != _profileEpoch ||
        index < 0 ||
        index >= widget.detail.episodes.length) {
      return;
    }
    _interactions.cancel();
    if (widget.handoff != null &&
        handoffPlan == null &&
        recoveryAction == null) {
      _handoffOwned = false;
      widget.handoff?.fail('接收端已更換播放內容');
    }
    if (index != _index) {
      _forceOnline = false;
      _subtitleTiming.reset();
      _subtitleOffset.value = 0;
      _subtitleAppearance.reset();
    }
    final warmed =
        handoffPlan ??
        (recoveryAction == null && _preloadEnabled && !widget.localOnly
            ? _preloader.take(
                widget.detail.drama,
                widget.detail.episodes[index],
                quality: _requestedQuality,
                online: _forceOnline,
                preserveOthers: CastController.current.isCasting,
              )
            : null);
    if (!CastController.current.isCasting) _preloader.clear();
    _seekSequence++;
    _acceptErrors = false;
    _pendingError = false;
    _errorTimer?.cancel();
    _health.reset();
    if (recoveryAction == null) _playIntent = playWhenReady;
    _resumePosition = position;
    _resumeGuard.begin(Duration(milliseconds: (position * 1000).round()));
    final request = _playback.open(
      index,
      quality: _requestedQuality,
      position: position,
      localOnly: widget.localOnly,
      online: _forceOnline,
      recoveryAction: recoveryAction,
      warmed: warmed,
      saveProgress: () => _saveProgress(flush: true),
      applySpeed: _interactions.applySpeed,
      applyTracks: (plan) async {
        await _trackPreferences.apply(
          _player,
          plan,
          widget.detail.drama,
          widget.detail.episodes[index],
        );
        await _subtitleTiming.apply(_player);
      },
      shouldPlay: () => _foreground && _playIntent,
      casting: () =>
          CastController.current.isCasting &&
          CastController.current.device != null,
      openCast: (plan) => _castPlayback.play(
        tracks: _trackPreferences.forPlan(
          plan,
          widget.detail.drama,
          widget.detail.episodes[index],
        ),
        isCurrent: () =>
            mounted &&
            !_closed &&
            index == _index &&
            _profileEpoch == widget.store.profileEpoch &&
            !widget.store.locked,
        device: CastController.current.device!,
        plan: plan,
        drama: widget.detail.drama,
        episode: widget.detail.episodes[index],
        position: Duration(milliseconds: (position * 1000).round()),
        fallbackDuration: _player.state.duration,
      ),
    );
    final ticket = _playback.generation;
    LanController.current?.detachPlayback(_lanIdentity);
    _lanIdentity = Object();
    _attachLanPlayback();
    try {
      final result = await request;
      if (result == null || !_playback.isCurrent(result.generation)) return;
      if (result.casting) {
        _resumeGuard.begin(Duration.zero);
        _playIntent = false;
      } else {
        _attachLanPlayback();
        _health.reset();
        _acknowledgeHandoff();
      }
      _menuRevision.value++;
    } catch (failure) {
      if (!_playback.isCurrent(ticket)) return;
      final error = failure is PlaybackCommandFailure ? failure.cause : failure;
      if (error is AppFailure &&
          error.code == 'playback_expired' &&
          _playback.refreshExpired()) {
        await _play(
          index,
          position: position,
          recoveryAction: PlaybackRecoveryAction.refresh,
        );
      } else if (failure is PlaybackCommandFailure && failure.recoverable) {
        _acceptErrors = true;
        _queueRecovery();
      } else {
        final message = switch (error) {
          AppFailure(code: 'playback_preview') => '站源只提供試看，請改選其他可播放的分集。',
          AppFailure(code: 'playback_authorization') => '站源授權已失效，請稍後重試。',
          AppFailure(:final message) => message,
          _ => '無法播放此分集，請重試或切換分集。',
        };
        _playback.fail(
          message,
          local:
              (error is AppFailure && error.code == 'local_media') ||
              (widget.localOnly && !_forceOnline),
        );
        widget.handoff?.fail(message);
      }
    }
  }

  Future<void> _switchOnline() async {
    _forceOnline = true;
    await _retry();
  }

  Future<void> _retry({int? quality}) async {
    final position = _currentPosition;
    if (quality != null) {
      _requestedQuality = quality;
    }
    await _play(
      _index,
      position: position,
      playWhenReady: quality == null || _error != null || _player.state.playing,
    );
  }

  bool get _showFullscreen =>
      _television ||
      _fullscreen ||
      (_mobile &&
          !_automaticFullscreenSuppressed &&
          _aspectRatio >= 1 &&
          MediaQuery.orientationOf(context) == Orientation.landscape);

  Future<void> _rotate() async {
    if (_rotating || _television) {
      return;
    }
    final fullscreen = !_showFullscreen;
    final previous = _fullscreen;
    final previousSuppressed = _automaticFullscreenSuppressed;
    _interactions.cancel();
    _rotating = true;
    setState(() {
      _fullscreen = fullscreen;
      _automaticFullscreenSuppressed = !fullscreen;
    });
    try {
      if (Platform.isWindows) {
        await windowManager.setFullScreen(fullscreen);
      } else if (_mobile) {
        if (fullscreen) {
          await SystemChrome.setPreferredOrientations(
            _aspectRatio >= 1
                ? [
                    DeviceOrientation.landscapeLeft,
                    DeviceOrientation.landscapeRight,
                  ]
                : [
                    DeviceOrientation.portraitUp,
                    DeviceOrientation.portraitDown,
                  ],
          );
        } else {
          await SystemChrome.setPreferredOrientations(DeviceOrientation.values);
        }
      }
    } catch (_) {
      if (mounted && !_closed) {
        setState(() {
          _fullscreen = previous;
          _automaticFullscreenSuppressed = previousSuppressed;
        });
        _notice('無法切換全螢幕，請重試');
      }
    } finally {
      _rotating = false;
      if (mounted && !_closed) _scheduleSystemUi();
    }
  }

  void _notice(String message) {
    if (!mounted || _closed) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _setPreferences(PlaybackPreferences preferences) async {
    if (_closed || widget.store.profileEpoch != _profileEpoch) {
      throw StateError('目前使用者已變更');
    }
    _interactions.cancel();
    await widget.store.setPlaybackPreferences(preferences);
    if (!mounted || _closed) return;
    final qualityChanged = preferences.quality != _requestedQuality;
    setState(() {
      _speed = preferences.speed;
      _requestedQuality = preferences.quality;
      _autoAdvance = preferences.autoAdvance;
      _preloadEnabled = preferences.preload;
    });
    if (qualityChanged || !_preloadEnabled) _preloader.clear();
    _syncPreload();
    _menuRevision.value++;
    await _interactions.applySpeed();
    if (qualityChanged && _plan?.local != true) {
      await _retry(quality: preferences.quality);
    }
  }

  Future<void> _toggleFavorite() async {
    try {
      await widget.store.toggleFavorite(widget.detail.drama);
    } catch (_) {
      _notice('追劇記錄無法儲存，請檢查儲存空間後重試');
    }
  }

  final _trackPreferences = PlaybackTrackPreferences();
  final _subtitleTiming = SubtitleTiming();
  final _subtitleOffset = ValueNotifier<double>(0);
  final _subtitleAppearance = SubtitleAppearance();

  Future<void> _openTracks() async {
    if (_closed || _plan == null || CastController.current.isCasting) {
      _notice('請在本機播放影片時選擇音軌與字幕');
      return;
    }
    final generation = _playback.generation;
    await showDialog<void>(
      context: context,
      builder: (_) => ValueListenableBuilder<double>(
        valueListenable: _subtitleOffset,
        builder: (context, offset, child) => PlayerTracksDialog(
          subtitleOffsetSeconds: offset,
          onTimingShift: (delta) => _shiftSubtitle(delta),
          onTimingReset: () => _resetSubtitleTiming(),
          appearance: _subtitleAppearance,
          onAppearanceChanged: () async =>
              await _subtitleAppearance.apply(_player),
          player: _player,
          television: _television,
          importBudget: _trackPreferences.importBudget,
          searchQueries: subtitleKeywords(
            widget.detail.drama.title,
            sourceId: widget.detail.drama.sourceId,
            fragments: [widget.detail.episodes[_index].title],
          ),
          onAudioSelected: (track) => _trackPreferences.capture(
            _player,
            _plan!,
            widget.detail.drama,
            widget.detail.episodes[_index],
            audio: track,
          ),
          onSubtitleSelected: (track) => _trackPreferences.capture(
            _player,
            _plan!,
            widget.detail.drama,
            widget.detail.episodes[_index],
            subtitle: track,
          ),
          isCurrent: () =>
              mounted && !_closed && _playback.isCurrent(generation),
        ),
      ),
    );
  }

  Future<void> _shiftSubtitle(double delta) async {
    if (_closed || _plan == null || CastController.current.isCasting) return;
    _subtitleTiming.shift(delta);
    _subtitleOffset.value = _subtitleTiming.offsetSeconds;
    await _subtitleTiming.apply(_player);
    if (mounted && !_closed) setState(() {});
  }

  Future<void> _resetSubtitleTiming() async {
    if (_closed || _plan == null || CastController.current.isCasting) return;
    _subtitleTiming.reset();
    _subtitleOffset.value = 0;
    await _subtitleTiming.apply(_player);
    if (mounted && !_closed) setState(() {});
  }

  Future<void> _markSkip(SkipTarget target) async {
    final base = _skipPlan ?? const EpisodeSkipPlan();
    final position = _currentPosition;
    final next = switch (target) {
      SkipTarget.introStart => base.copyWith(introStart: position),
      SkipTarget.introEnd => base.copyWith(introEnd: position),
      SkipTarget.outroStart => base.copyWith(outroStart: position),
      SkipTarget.outroEnd => base.copyWith(outroEnd: position),
    };
    await DramaSkipStore.save(widget.detail.drama.id, next);
    if (mounted && !_closed) setState(() => _skipPlan = next);
    _menuRevision.value++;
  }

  Future<void> _setSkipAuto(bool value) async {
    final next = (_skipPlan ?? const EpisodeSkipPlan()).copyWith(auto: value);
    await DramaSkipStore.save(widget.detail.drama.id, next);
    if (mounted && !_closed) setState(() => _skipPlan = next);
    _menuRevision.value++;
  }

  Future<void> _clearSkip() async {
    await DramaSkipStore.clear(widget.detail.drama.id);
    if (mounted && !_closed) setState(() => _skipPlan = null);
    _menuRevision.value++;
  }

  Future<void> _openPanel(PlayerMenuSection section) async {
    if (_panelOpen || _closed) return;
    _interactions.cancel();
    setState(() => _panelOpen = true);
    try {
      final index = await showDialog<int>(
        context: context,
        builder: (menuContext) => Theme(
          data: AppTheme.dark,
          child: AnimatedBuilder(
            animation: Listenable.merge([
              _menuRevision,
              widget.store,
              _preloader,
            ]),
            builder: (_, _) => PlayerMenu(
              section: section,
              category: widget.detail.drama.category,
              movie: isMovieDrama(widget.detail.drama),
              episodes: widget.detail.episodes,
              currentIndex: _index,
              preferences: _preferences,
              qualities: _plan?.qualities ?? [],
              actualQuality: _plan?.quality ?? 0,
              local: _plan?.local == true,
              favorite: widget.store.isFavorite(widget.detail.drama.id),
              mobile: _mobile,
              onEpisode: (index) => Navigator.pop(menuContext, index),
              onPreferences: _setPreferences,
              onTracks: _openTracks,
              skipPlan: _skipPlan ?? const EpisodeSkipPlan(),
              currentPosition: _currentPosition,
              durationSeconds: (_player.state.duration.inMilliseconds) / 1000,
              onSkipMark: _markSkip,
              onSkipAuto: _setSkipAuto,
              onSkipClear: _clearSkip,
              preloadStatus: _preloader.status,
              onFavorite: () =>
                  widget.store.toggleFavorite(widget.detail.drama),
            ),
          ),
        ),
      );
      if (mounted && !_closed && index != null && index != _index) {
        await _play(index);
      }
    } finally {
      if (mounted && !_closed) {
        setState(() => _panelOpen = false);
        _playerFocus.requestFocus();
      }
    }
  }

  Future<void> _seekTo(Duration target) async {
    if (_closed || _loading || _error != null) return;
    _handoffOwned = false;
    widget.handoff?.fail('接收端已调整播放位置');
    if (CastController.current.isCasting) {
      try {
        await CastController.current.seek(target);
      } catch (error) {
        _notice('投放跳轉失敗：$error');
      }
      return;
    }
    _resumeGuard.begin(Duration.zero);
    final ticket = ++_seekSequence;
    final generation = _playback.generation;
    var succeeded = false;
    try {
      await _player.seek(target);
      succeeded = true;
    } catch (_) {
      _notice('跳轉失敗，請重試');
    } finally {
      if (!_closed &&
          ticket == _seekSequence &&
          _playback.isCurrent(generation)) {
        if (succeeded) _resumePosition = target.inMilliseconds / 1000;
      }
    }
  }

  void _seek(int seconds) {
    final remote = CastController.current.isCasting;
    final position = remote
        ? CastController.current.position
        : _player.state.position;
    final maxDuration = remote
        ? CastController.current.duration
        : _player.state.duration;
    final desired = position + Duration(seconds: seconds);
    final target = desired < Duration.zero
        ? Duration.zero
        : maxDuration > Duration.zero && desired > maxDuration
        ? maxDuration
        : desired;
    unawaited(_seekTo(target));
  }

  Future<void> _televisionEpisodes(BuildContext context) async {
    if (_panelOpen || _closed) return;
    setState(() => _panelOpen = true);
    int? index;
    try {
      index = await showDialog<int>(
        context: context,
        builder: (_) => TelevisionEpisodeDialog(
          episodes: widget.detail.episodes,
          category: widget.detail.drama.category,
          movie: isMovieDrama(widget.detail.drama),
          currentIndex: _index,
        ),
      );
    } finally {
      if (mounted && !_closed) setState(() => _panelOpen = false);
    }
    if (index != null && mounted && !_closed && index != _index) {
      await _play(index);
    }
  }

  Future<void> _televisionSettings(BuildContext context) async {
    if (_panelOpen || _closed) return;
    setState(() => _panelOpen = true);
    TelevisionPlaybackSetting? selection;
    try {
      selection = await showDialog<TelevisionPlaybackSetting>(
        context: context,
        builder: (_) => AnimatedBuilder(
          animation: Listenable.merge([_preloader]),
          builder: (_, _) => TelevisionSettingsDialog(
            speed: _speed,
            quality: _requestedQuality,
            qualities: _plan?.qualities ?? [],
            favorite: widget.store.isFavorite(widget.detail.drama.id),
            onFavorite: _toggleFavorite,
            onTracks: _openTracks,
            autoAdvance: _autoAdvance,
            preload: _preloadEnabled,
            preloadStatus: _preloader.status,
          ),
        ),
      );
    } finally {
      if (mounted && !_closed) setState(() => _panelOpen = false);
    }
    if (selection == null || !mounted || _closed) return;
    try {
      await _setPreferences(
        _preferences.copyWith(
          speed: selection.speed,
          quality: selection.quality,
          autoAdvance: selection.autoAdvance,
          preload: selection.preload,
        ),
      );
    } catch (_) {
      _notice('播放偏好無法儲存，請重試');
    }
  }

  void _back() {
    if (_showFullscreen && !_television) {
      _rotate();
    } else {
      Navigator.of(context).maybePop();
    }
  }

  @override
  void dispose() {
    _playback.removeListener(_playbackChanged);
    _playback.stopAccepting();
    LanController.current?.detachPlayback(_lanIdentity);
    widget.handoff?.fail('接收端已退出播放');
    widget.store.removeListener(_accessChanged);
    CastController.current.removeListener(_castPlaybackChanged);
    _preloader.dispose();
    _playback.invalidate();
    WidgetsBinding.instance.removeObserver(this);
    _saveTimer?.cancel();
    _healthTimer?.cancel();
    _errorTimer?.cancel();
    _interactions.dispose();
    _playerFocus.dispose();
    _menuRevision.dispose();
    _events.dispose();
    unawaited(
      _shutdownPlayer().catchError((Object error) {
        AppDiagnostics.record('player_close_failed', message: error);
      }),
    );
    if (Platform.isWindows) {
      unawaited(windowManager.setFullScreen(false));
    } else if (_mobile) {
      unawaited(
        SystemChrome.setPreferredOrientations(DeviceOrientation.values),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    } else if (_television && Platform.isAndroid) {
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    super.dispose();
  }

  bool _playbackNotifierDisposed = false;
  late final _playerLifecycle = PlayerLifecycle(
    begin: () {
      _playback.stopAccepting();
      _acceptErrors = false;
      _playIntent = false;
      _playback.invalidate();
      _saveTimer?.cancel();
      _healthTimer?.cancel();
      _errorTimer?.cancel();
    },
    saveProgress: () => _saveProgress(flush: true, strict: true),
    pause: _player.pause,
    closePreparation: _playback.closePreparation,
    waitSettings: () => _interactions.pendingRates.catchError((Object _) {}),
    markStopped: _playback.markStopped,
    disposePlayer: _player.dispose,
    releaseSessions: _playback.releaseResources,
    onStage: (label) => ShutdownCoordinator.current.stage.value = label,
  );
  Future<void> _shutdownPlayer() => _playerLifecycle.close().then((_) {
    if (!mounted && !_playbackNotifierDisposed) {
      _playbackNotifierDisposed = true;
      _playback.dispose();
      ShutdownCoordinator.current.unregister(this);
    }
  });

  @override
  Widget build(BuildContext context) => Theme(
    data: _television ? televisionTheme(AppTheme.dark) : AppTheme.dark,
    child: AnnotatedRegion<SystemUiOverlayStyle>(
      value: AppTheme.systemBars(Brightness.dark),
      child: Builder(builder: _buildPlayer),
    ),
  );

  Widget _buildPlayer(BuildContext context) {
    final title = widget.detail.drama.title;
    final episode = widget.detail.episodes[_index];
    final fullscreen = _showFullscreen;
    return PopScope(
      canPop: _television || !fullscreen,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && fullscreen && !_television) {
          _rotate();
        }
      },
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _back,
          const SingleActivator(LogicalKeyboardKey.goBack): _back,
        },
        child: Focus(
          focusNode: _playerFocus,
          onKeyEvent: (_, event) {
            if (_television ||
                _panelOpen ||
                !_playerFocus.hasPrimaryFocus ||
                !(ModalRoute.of(context)?.isCurrent ?? true)) {
              return KeyEventResult.ignored;
            }
            return _interactions.key(event);
          },
          autofocus: !_television,
          canRequestFocus: !_television,
          skipTraversal: _television,
          child: Scaffold(
            backgroundColor: Colors.black,
            appBar: fullscreen
                ? null
                : AppBar(
                    title: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    backgroundColor: const Color(0xFF101114),
                    actions: [
                      IconButton(
                        tooltip: '旋轉與全螢幕',
                        onPressed: _rotate,
                        icon: const Icon(Icons.screen_rotation_alt_rounded),
                      ),
                    ],
                  ),
            body: SafeArea(
              top: false,
              bottom: !fullscreen,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final desktop = constraints.maxWidth >= 840;
                  if (fullscreen) {
                    return _videoPane(context);
                  }
                  if (desktop ||
                      constraints.maxWidth > constraints.maxHeight * 1.3) {
                    return Row(
                      children: [
                        Expanded(
                          child: Column(
                            children: [
                              Expanded(child: _videoPane(context)),
                              _actionBar(episode),
                            ],
                          ),
                        ),
                        SizedBox(
                          width: desktop ? 312 : 210,
                          child: _episodePanel(),
                        ),
                      ],
                    );
                  }
                  final height = (constraints.maxWidth / _aspectRatio).clamp(
                    0.0,
                    constraints.maxHeight * .64,
                  );
                  return Column(
                    children: [
                      SizedBox(
                        height: height,
                        width: double.infinity,
                        child: _videoPane(context),
                      ),
                      _actionBar(episode),
                      Expanded(child: _episodePanel()),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _videoPane(BuildContext context) {
    final title =
        '${widget.detail.drama.title} · ${episodeStreamLabel(widget.detail.drama.category, widget.detail.episodes[_index].number, movie: isMovieDrama(widget.detail.drama))}${_plan?.local == true ? ' · 本機' : ''}${widget.detail.episodes[_index].vip ? ' · VIP 試看' : ''}${(_plan?.routeIndex ?? 0) > 0 ? ' · 線路 ${_plan!.routeIndex + 1}' : ''}';
    final Widget controls = _television
        ? TelevisionControls(
            player: _player,
            category: widget.detail.drama.category,
            movie: isMovieDrama(widget.detail.drama),
            title: title,
            enabled: !_loading && _error == null,
            onTogglePlayback: _togglePlayback,
            onSeek: _seek,
            onPrevious: _index > 0 ? () => _play(_index - 1) : null,
            onNext: _index + 1 < widget.detail.episodes.length
                ? () => _play(_index + 1)
                : null,
            onEpisodes: () => _televisionEpisodes(context),
            onSettings: () => _televisionSettings(context),
            onBack: _back,
            onPush: widget.mediaId == null ? _pushToDevice : null,
            onCast:
                _plan == null ||
                    (!_plan!.local &&
                        !widget.repository
                            .sourceCapabilities(widget.detail.drama.source)
                            .casting)
                ? null
                : _castToDevice,
            castController: CastController.current,
          )
        : PlayerControls(
            player: _player,
            interactions: _interactions,
            category: widget.detail.drama.category,
            movie: isMovieDrama(widget.detail.drama),
            enabled: !_loading && _error == null,
            panelOpen: _panelOpen,
            fullscreen: _showFullscreen,
            title: title,
            onTogglePlayback: _togglePlayback,
            swipeEnabled: _mobile,
            onFullscreen: _rotate,
            onFocusSurface: _playerFocus.requestFocus,
            onSeek: _seekTo,
            speed: _speed,
            qualityLabel: _qualityLabel,
            onEpisodes: () => _openPanel(PlayerMenuSection.episodes),
            onSpeed: () => _openPanel(PlayerMenuSection.speed),
            onQuality: () => _openPanel(PlayerMenuSection.quality),
            onSettings: () => _openPanel(PlayerMenuSection.settings),
            onPush: widget.mediaId == null ? _pushToDevice : null,
            onCast:
                _plan == null ||
                    (!_plan!.local &&
                        !widget.repository
                            .sourceCapabilities(widget.detail.drama.source)
                            .casting)
                ? null
                : _castToDevice,
            onPrevious: _index > 0 ? () => _play(_index - 1) : null,
            onNext: _index + 1 < widget.detail.episodes.length
                ? () => _play(_index + 1)
                : null,
          );
    return PlayerVideoViewport(
      videoPaneKey: _videoPaneKey,
      videoController: _video,
      videoBuilder: widget.videoBuilder,
      controls: controls,
      loading: _loading,
      loadingMessage: _loadingMessage,
      error: _error,
      onRetry: _retry,
      retryAction: _localFailure ? '重試本機播放' : '重試播放',
      secondaryAction: _localFailure && widget.allowOnlineFallback
          ? TextButton.icon(
              onPressed: _switchOnline,
              icon: const Icon(Icons.cloud_outlined),
              label: const Text('改為線上播放'),
            )
          : !_localFailure &&
                !widget.localOnly &&
                widget.repository.supportsSourceManagement
          ? SourceDiagnosticsButton(
              repository: widget.repository,
              store: widget.store,
              drama: widget.detail.drama,
            )
          : null,
      showFullscreenActions: _showFullscreen && !_television,
      onExitFullscreen: _rotate,
      onEpisodes: () => _openPanel(PlayerMenuSection.episodes),
      onSettings: () => _openPanel(PlayerMenuSection.settings),
      saveWarning: _saveWarning,
      onRetrySave: _saveProgress,
    );
  }

  Widget _actionBar(Episode episode) => Container(
    color: const Color(0xFF191A20),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          IconButton(
            tooltip: episodeStreamStepLabel(
              widget.detail.drama.category,
              movie: isMovieDrama(widget.detail.drama),
              previous: true,
            ),
            onPressed: _index > 0 ? () => _play(_index - 1) : null,
            icon: const Icon(Icons.skip_previous_rounded),
          ),
          Flexible(
            child: TextButton(
              onPressed: () => _openPanel(PlayerMenuSection.episodes),
              child: Text(
                '${episodeStreamLabel(widget.detail.drama.category, episode.number, movie: isMovieDrama(widget.detail.drama))} ▾',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          IconButton(
            tooltip: episodeStreamStepLabel(
              widget.detail.drama.category,
              movie: isMovieDrama(widget.detail.drama),
              previous: false,
            ),
            onPressed: _index + 1 < widget.detail.episodes.length
                ? () => _play(_index + 1)
                : null,
            icon: const Icon(Icons.skip_next_rounded),
          ),
          const Spacer(),
          if (constraints.maxWidth >= 440)
            TextButton(
              onPressed: () => _openPanel(PlayerMenuSection.speed),
              child: Text('${_speed}x'),
            ),
          if (constraints.maxWidth >= 560)
            TextButton(
              onPressed: () => _openPanel(PlayerMenuSection.quality),
              child: Text(_qualityLabel),
            ),
          if (widget.mediaId == null)
            LanPushButton(
              key: const ValueKey('player-lan-push'),
              onPressed: _loading || _error != null ? null : _pushToDevice,
            ),
          IconButton(
            key: const ValueKey('player-skip-settings'),
            tooltip: 'Skip intro and outro · per drama',
            onPressed: () => _openPanel(PlayerMenuSection.skip),
            icon: const Icon(Icons.fast_forward_rounded),
          ),
          IconButton(
            key: const ValueKey('player-playback-settings'),
            tooltip: '播放設定 · 畫質與倍速',
            onPressed: () => _openPanel(PlayerMenuSection.settings),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
    ),
  );

  Widget _episodePanel() => ColoredBox(
    color: const Color(0xFF101114),
    child: PlayerEpisodeGrid(
      episodes: widget.detail.episodes,
      category: widget.detail.drama.category,
      movie: isMovieDrama(widget.detail.drama),
      currentIndex: _index,
      onSelected: (index) => _play(index),
    ),
  );
}
