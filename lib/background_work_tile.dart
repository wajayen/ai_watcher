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
  List<BackgroundWorkSnapshot> _statuses = [];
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
    final status = await BackgroundWorkMonitor.readAll();
    if (mounted && widget.allowed()) setState(() => _statuses = status);
  }

  Future<void> _retry([String? task]) async {
    if (!widget.allowed()) return;
    final statuses = await BackgroundWorkMonitor.readAll();
    if (!mounted || !widget.allowed()) return;
    final needsVerification = statuses.any(
      (status) =>
          (task == null || status.task == task) && status.phase == 'verify',
    );
    if (needsVerification) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('核對上次操作結果'),
          content: const Text('上次操作可能已完成。請先核對下載與本機成品，再重新檢查。'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('已核對，重新檢查'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || !widget.allowed()) return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      await BackgroundDownloads.retryWork(
        task: task,
        verified: needsVerification,
      );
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
    key: const PageStorageKey('background-work-tile'),
    leading: const Icon(Icons.work_history_outlined),
    title: const Text('背景工作狀態'),
    subtitle: Text(
      _statuses.any(
            (status) => {'waiting', 'blocked', 'verify'}.contains(status.phase),
          )
          ? '有工作需要處理，其他工作繼續運行'
          : '分別查看背景工作的最近狀態',
    ),
    childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    children: [
      for (final status in _statuses)
        ListTile(
          title: Text(status.taskLabel),
          subtitle: Text(
            [
              status.label,
              if (status.updatedAt != null)
                '狀態時間：${status.updatedAt!.toLocal()}',
              if (status.issue != null)
                '最近故障：${status.issue!['message'] ?? ''}',
              if (status.failures > 0) '連續失敗：${status.failures} 次',
              if (status.retryAt != null) '下次重試：${status.retryAt!.toLocal()}',
            ].join('\n'),
          ),
          trailing: BackgroundWorkMonitor.names.containsKey(status.task)
              ? TextButton(
                  onPressed: _busy ? null : () => _retry(status.task),
                  child: const Text('重試'),
                )
              : null,
        ),
      if (_message != null) Text(_message!),
      Wrap(
        spacing: 12,
        children: [
          TextButton(
            onPressed: _busy ? null : _refresh,
            child: const Text('重新整理'),
          ),
          FilledButton(
            onPressed: _busy ? null : () => _retry(),
            child: const Text('重試背景工作'),
          ),
        ],
      ),
    ],
  );
}
