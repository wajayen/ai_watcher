part of 'player_screen.dart';

extension _PlayerScreenViews on _PlayerScreenState {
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
                        tooltip: '旋轉與全屏',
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
        '${widget.detail.drama.title} · 第 ${widget.detail.episodes[_index].number} 集${_plan?.local == true ? ' · 本地' : ''}${widget.detail.episodes[_index].vip ? ' · VIP 試看' : ''}${(_plan?.routeIndex ?? 0) > 0 ? ' · 線路 ${_plan!.routeIndex + 1}' : ''}';
    final Widget controls = _television
        ? TelevisionControls(
            player: _player,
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
          )
        : PlayerControls(
            player: _player,
            interactions: _interactions,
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
            onPrevious: _index > 0 ? () => _play(_index - 1) : null,
            onNext: _index + 1 < widget.detail.episodes.length
                ? () => _play(_index + 1)
                : null,
          );
    final layeredControls = Stack(
      fit: StackFit.expand,
      children: [
        DanmakuOverlay(controller: _danmaku, aspectRatio: _aspectRatio),
        controls,
      ],
    );
    return Stack(
      key: _videoPaneKey,
      fit: StackFit.expand,
      children: [
        if (widget.videoBuilder != null)
          widget.videoBuilder!(layeredControls)
        else
          Video(
            controller: _video!,
            fit: BoxFit.contain,
            controls: (_) => layeredControls,
          ),
        if (_loading)
          ColoredBox(
            color: Colors.black.withValues(alpha: .78),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(_loadingMessage),
                ],
              ),
            ),
          ),
        if (_error != null)
          ColoredBox(
            color: Colors.black.withValues(alpha: .9),
            child: StatusPanel(
              title: '暫時無法播放',
              message: _error!,
              onRetry: () => _retry(),
              action: _localFailure ? '重試本地播放' : '重試播放',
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
              icon: Icons.play_disabled_rounded,
            ),
          ),
        if ((_loading || _error != null) && _showFullscreen && !_television)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Row(
                children: [
                  IconButton(
                    tooltip: '退出全屏',
                    onPressed: _rotate,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => _openPanel(PlayerMenuSection.episodes),
                    child: const Text('選集'),
                  ),
                  IconButton(
                    tooltip: '播放設定',
                    onPressed: () => _openPanel(PlayerMenuSection.settings),
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ],
              ),
            ),
          ),
        if (_saveWarning != null)
          Positioned(
            top: 52,
            left: 12,
            right: 12,
            child: SafeArea(
              bottom: false,
              child: Material(
                color: const Color(0xE6322424),
                borderRadius: BorderRadius.circular(8),
                child: Padding(
                  padding: const EdgeInsets.all(8),
                  child: Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(_saveWarning!, style: const TextStyle(fontSize: 12)),
                      TextButton(
                        onPressed: _saveProgress,
                        child: const Text('重試儲存'),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _actionBar(Episode episode) => Container(
    color: const Color(0xFF191A20),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    child: LayoutBuilder(
      builder: (context, constraints) => Row(
        children: [
          IconButton(
            tooltip: '上一集',
            onPressed: _index > 0 ? () => _play(_index - 1) : null,
            icon: const Icon(Icons.skip_previous_rounded),
          ),
          Flexible(
            child: TextButton(
              onPressed: () => _openPanel(PlayerMenuSection.episodes),
              child: Text(
                '第 ${episode.number} 集 ▾',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          IconButton(
            tooltip: '下一集',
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
            key: const ValueKey('player-danmaku-settings'),
            tooltip: '播放設定 · 畫質、倍速與彈幕',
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
      currentIndex: _index,
      onSelected: (index) => _play(index),
    ),
  );
}
