import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'widgets.dart';

class PlayerVideoViewport extends StatelessWidget {
  const PlayerVideoViewport({
    super.key,
    required this.videoPaneKey,
    required this.videoController,
    required this.videoBuilder,
    required this.danmaku,
    required this.controls,
    required this.loading,
    required this.loadingMessage,
    required this.error,
    required this.onRetry,
    required this.retryAction,
    required this.secondaryAction,
    required this.showFullscreenActions,
    required this.onExitFullscreen,
    required this.onEpisodes,
    required this.onSettings,
    required this.saveWarning,
    required this.onRetrySave,
  });

  final Key videoPaneKey;
  final VideoController? videoController;
  final Widget Function(Widget)? videoBuilder;
  final Widget danmaku;
  final Widget controls;
  final bool loading;
  final String loadingMessage;
  final String? error;
  final VoidCallback onRetry;
  final String retryAction;
  final Widget? secondaryAction;
  final bool showFullscreenActions;
  final VoidCallback onExitFullscreen;
  final VoidCallback onEpisodes;
  final VoidCallback onSettings;
  final String? saveWarning;
  final VoidCallback onRetrySave;

  @override
  Widget build(BuildContext context) {
    final layeredControls = Stack(
      fit: StackFit.expand,
      children: [danmaku, controls],
    );
    return Stack(
      key: videoPaneKey,
      fit: StackFit.expand,
      children: [
        if (videoBuilder != null)
          videoBuilder!(layeredControls)
        else
          Video(
            controller: videoController!,
            fit: BoxFit.contain,
            controls: (_) => layeredControls,
          ),
        if (loading)
          ColoredBox(
            color: Colors.black.withValues(alpha: .78),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(),
                  const SizedBox(height: 16),
                  Text(loadingMessage),
                ],
              ),
            ),
          ),
        if (error != null)
          ColoredBox(
            color: Colors.black.withValues(alpha: .9),
            child: StatusPanel(
              title: '暫時無法播放',
              message: error!,
              onRetry: onRetry,
              action: retryAction,
              secondaryAction: secondaryAction,
              icon: Icons.play_disabled_rounded,
            ),
          ),
        if ((loading || error != null) && showFullscreenActions)
          SafeArea(
            child: Align(
              alignment: Alignment.topCenter,
              child: Row(
                children: [
                  IconButton(
                    tooltip: '退出全屏',
                    onPressed: onExitFullscreen,
                    icon: const Icon(Icons.arrow_back_rounded),
                  ),
                  const Spacer(),
                  TextButton(onPressed: onEpisodes, child: const Text('選集')),
                  IconButton(
                    tooltip: '播放設定',
                    onPressed: onSettings,
                    icon: const Icon(Icons.tune_rounded),
                  ),
                ],
              ),
            ),
          ),
        if (saveWarning != null)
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
                      Text(saveWarning!, style: const TextStyle(fontSize: 12)),
                      TextButton(
                        onPressed: onRetrySave,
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
}
