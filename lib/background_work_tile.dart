import 'dart:async';

import 'package:flutter/material.dart';

import 'background_downloads.dart';
import 'background_work_monitor.dart';
import 'app_diagnostics.dart';

class BackgroundWorkTile extends StatefulWidget {
  const BackgroundWorkTile({super.key, required this.allowed});
  final bool Function() allowed;
  @override
  State<BackgroundWorkTile> createState() => _BackgroundWorkTileState();
}

class _BackgroundWorkTileState extends State<BackgroundWorkTile> {
  BackgroundWorkSnapshot _status = const BackgroundWorkSnapshot();
  Timer? _timer;
  bool _busy = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
    _timer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => unawaited(_refresh()),
    );
  }

  Future<void> _refresh() async {
    if (!widget.allowed()) return;
    final status = await BackgroundWorkMonitor.read();
    if (mounted && widget.allowed()) setState(() => _status = status);
  }

  Future<void> _retry() async {
    if (!widget.allowed()) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await BackgroundDownloads.retryWork();
      if (mounted) setState(() => _message = '已要求重試背景工作；手動暫停的下載會保持暫停。');
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _message = AppDiagnostics.sanitize(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ExpansionTile(
    leading: const Icon(Icons.work_history_outlined),
    title: const Text('背景工作狀態'),
    subtitle: Text(_status.label),
    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    children: [
      if (_status.updatedAt != null)
        Text('狀態時間：${_status.updatedAt!.toLocal()}'),
      if (_status.issue != null) ...[
        Text('最近故障：${_status.issue!['stage'] ?? ''}'),
        Text('${_status.issue!['message'] ?? ''}'),
      ],
      if (_status.failures > 0) Text('連續失敗：${_status.failures} 次'),
      if (_status.retryAt != null) Text('下次重試：${_status.retryAt!.toLocal()}'),
      if (_message != null) Text(_message!),
      Wrap(
        spacing: 12,
        children: [
          TextButton(
            onPressed: _busy ? null : _refresh,
            child: const Text('重新整理'),
          ),
          FilledButton(
            onPressed: _busy ? null : _retry,
            child: const Text('重試背景工作'),
          ),
        ],
      ),
    ],
  );
}
