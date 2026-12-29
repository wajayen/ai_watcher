import 'package:dart_cast/dart_cast.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'cast_controller.dart';
import 'cast_error_text.dart';
import 'widgets.dart';

Future<void> showCastDialog(
  BuildContext context, {
  required CastController controller,
  required Future<void> Function(CastDevice device) onCast,
}) async {
  await showDialog<void>(
    context: context,
    builder: (context) => _CastDialog(controller: controller, onCast: onCast),
  );
}

class _CastDialog extends StatefulWidget {
  const _CastDialog({required this.controller, required this.onCast});

  final CastController controller;
  final Future<void> Function(CastDevice device) onCast;

  @override
  State<_CastDialog> createState() => _CastDialogState();
}

class _CastDialogState extends State<_CastDialog> {
  String? _error;
  String? _connectingDevice;
  double? _seekPreview;
  double? _volumePreview;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_changed);
    if (!widget.controller.isCasting) widget.controller.discover();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  Future<void> _cast(CastDevice device) async {
    setState(() {
      _error = null;
      _connectingDevice = device.id;
    });
    try {
      await widget.onCast(device);
      if (mounted) Navigator.of(context).pop();
    } catch (error) {
      if (mounted) setState(() => _error = '無法投放：${castErrorText(error)}');
    } finally {
      if (mounted) setState(() => _connectingDevice = null);
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = widget.controller;
    final activeDevice = controller.device;
    return AlertDialog(
      title: const Text('投放到電視'),
      content: SizedBox(
        width: (MediaQuery.sizeOf(context).width - 48).clamp(0, 440),
        child: controller.isCasting && activeDevice != null
            ? _activeSession(controller, activeDevice)
            : _deviceList(controller),
      ),
      actions: [
        if (!controller.isCasting)
          TextButton.icon(
            onPressed: controller.scanning ? null : controller.discover,
            icon: controller.scanning
                ? const SizedBox.square(
                    dimension: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
            label: Text(controller.scanning ? '正在搜尋' : '重新搜尋'),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('關閉'),
        ),
      ],
    );
  }

  Widget _activeSession(CastController controller, CastDevice device) {
    final playing = controller.isPlaying;
    final duration = controller.duration.inMilliseconds / 1000;
    final position = controller.position.inMilliseconds / 1000;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.cast_connected_rounded),
          title: Text(device.name),
          subtitle: Text(_protocolName(device.protocol)),
        ),
        if (duration > 0) ...[
          Slider(
            value: (_seekPreview ?? position).clamp(0, duration),
            max: duration,
            onChanged: (value) => setState(() => _seekPreview = value),
            onChangeEnd: (value) async {
              try {
                await controller.seek(
                  Duration(milliseconds: (value * 1000).round()),
                );
              } catch (error) {
                if (mounted)
                  setState(() => _error = '跳轉失敗：${castErrorText(error)}');
              } finally {
                if (mounted) setState(() => _seekPreview = null);
              }
            },
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Text(
              '${formatPosition(position)} / ${formatPosition(duration)}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
        const SizedBox(height: 8),
        StreamBuilder<double>(
          stream: controller.session?.volumeStream,
          initialData: controller.session?.volume ?? 0.5,
          builder: (context, snapshot) {
            final volume = (_volumePreview ?? snapshot.data ?? 0.5)
                .clamp(0.0, 1.0)
                .toDouble();
            return Row(
              children: [
                Icon(
                  volume == 0
                      ? Icons.volume_off_rounded
                      : Icons.volume_up_rounded,
                  size: 20,
                ),
                Expanded(
                  child: Slider(
                    value: volume,
                    onChanged: (value) =>
                        setState(() => _volumePreview = value),
                    onChangeEnd: (value) async {
                      try {
                        await controller.setVolume(value);
                      } catch (error) {
                        if (mounted) {
                          setState(
                            () => _error = '調整電視音量失敗：${castErrorText(error)}',
                          );
                        }
                      } finally {
                        if (mounted) setState(() => _volumePreview = null);
                      }
                    },
                  ),
                ),
                SizedBox(
                  width: 38,
                  child: Text(
                    '${(volume * 100).round()}%',
                    textAlign: TextAlign.end,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ),
              ],
            );
          },
        ),
        Wrap(
          spacing: 8,
          children: [
            FilledButton.tonalIcon(
              onPressed: () async {
                try {
                  if (playing) {
                    await controller.pause();
                  } else {
                    await controller.play();
                  }
                } catch (error) {
                  if (mounted)
                    setState(() => _error = '控制失敗：${castErrorText(error)}');
                }
              },
              icon: Icon(playing ? Icons.pause_rounded : Icons.play_arrow),
              label: Text(playing ? '暫停' : '繼續播放'),
            ),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  await controller.stop();
                } catch (error) {
                  if (mounted)
                    setState(() => _error = '停止投放失敗：${castErrorText(error)}');
                }
              },
              icon: const Icon(Icons.stop_rounded),
              label: const Text('停止投放'),
            ),
          ],
        ),
        if (_error != null ||
            controller.playbackError != null ||
            controller.transmuxRetryNotice != null) ...[
          const SizedBox(height: 12),
          Text(
            (_error ??
                    controller.playbackError?.toString() ??
                    controller.transmuxRetryNotice ??
                    '')
                .replaceFirst(RegExp(r'^Bad state: '), ''),
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
          _diagnosticsInfo(controller),
        ],
      ],
    );
  }

  Widget _deviceList(CastController controller) {
    final devices = controller.devices;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (_error != null ||
            controller.playbackError != null ||
            controller.discoveryError != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _error ??
                      (controller.playbackError != null
                          ? controller.playbackError.toString()
                          : '搜尋裝置失敗：${controller.discoveryError}'),
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
                _diagnosticsInfo(controller),
              ],
            ),
          ),
        if (controller.scanning && devices.isEmpty)
          const Padding(
            padding: EdgeInsets.all(28),
            child: Column(
              children: [
                CircularProgressIndicator(),
                SizedBox(height: 12),
                Text('正在搜尋同一個 Wi-Fi 網路中的電視'),
              ],
            ),
          )
        else if (devices.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              '找不到裝置。請確認手機與電視連線至同一個 Wi-Fi 網路，且電視支援 Chromecast 或 DLNA。',
            ),
          )
        else
          SizedBox(
            height: 250,
            child: ListView.separated(
              shrinkWrap: true,
              itemCount: devices.length,
              separatorBuilder: (context, index) => const Divider(height: 1),
              itemBuilder: (context, index) {
                final device = devices[index];
                final connecting = _connectingDevice == device.id;
                return ListTile(
                  leading: const Icon(Icons.tv_rounded),
                  title: Text(device.name),
                  subtitle: Text(_protocolName(device.protocol)),
                  trailing: connecting
                      ? const SizedBox.square(
                          dimension: 22,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cast_rounded),
                  enabled: _connectingDevice == null,
                  onTap: () => _cast(device),
                );
              },
            ),
          ),
      ],
    );
  }

  String _protocolName(CastProtocol protocol) => switch (protocol) {
    CastProtocol.chromecast => 'Chromecast',
    CastProtocol.dlna => 'DLNA / UPnP',
    CastProtocol.airplay => 'AirPlay',
  };

  Widget _diagnosticsInfo(CastController controller) => ExpansionTile(
    key: const PageStorageKey('cast-diagnostics-tile'),
    tilePadding: EdgeInsets.zero,
    title: const Text('投放診斷資訊'),
    children: [
      SelectableText(controller.diagnosticSnapshot),
      Align(
        alignment: Alignment.centerRight,
        child: TextButton.icon(
          onPressed: () => Clipboard.setData(
            ClipboardData(text: controller.diagnosticSnapshot),
          ),
          icon: const Icon(Icons.copy_rounded),
          label: const Text('複製診斷資訊'),
        ),
      ),
    ],
  );
}
