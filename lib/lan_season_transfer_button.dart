import 'dart:async';
import 'package:flutter/material.dart';
import 'movie_stream.dart';
import 'lan_controller.dart';
import 'models.dart';
import 'settings_screen.dart' show storageSize;

class LanSeasonTransferButton extends StatelessWidget {
  const LanSeasonTransferButton({
    super.key,
    required this.link,
    required this.drama,
    this.onChanged,
  });
  final LanController link;
  final Drama drama;
  final VoidCallback? onChanged;
  Future<void> _transfer(BuildContext context, bool move) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(move ? '整季搬移到本機？' : '整季複製到本機？'),
        content: Text(
          '${drama.title}\n將重新讀取此劇目全部已完成下載的分集，包含尚未展開或載入的集數。\n${move ? '逐集完整保存並核對後才刪除來源；取消時，已搬移的集數不會回復。' : '複製後保留來源檔案。'}\n本機已有成品或一般下載工作的集數會略過；中斷傳輸可續傳，再次操作同一整季可接續未完成清單。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(move ? '整季搬移' : '整季複製'),
          ),
        ],
      ),
    );
    if (approved != true || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          LanSeasonTransferDialog(link: link, drama: drama, move: move),
    );
    if (context.mounted) onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
    tooltip: '整季複製或搬移',
    enabled: (link.connection?.fileTransfer ?? 0) >= 1,
    icon: const Icon(Icons.folder_copy_outlined),
    onSelected: (move) => unawaited(_transfer(context, move)),
    itemBuilder: (_) => const [
      PopupMenuItem(value: false, child: Text('整季複製到本機')),
      PopupMenuItem(value: true, child: Text('整季搬移到本機')),
    ],
  );
}

class LanSeasonTransferDialog extends StatefulWidget {
  const LanSeasonTransferDialog({
    super.key,
    required this.link,
    required this.drama,
    required this.move,
  });
  final LanController link;
  final Drama drama;
  final bool move;
  @override
  State<LanSeasonTransferDialog> createState() =>
      _LanSeasonTransferDialogState();
}

class _LanSeasonTransferDialogState extends State<LanSeasonTransferDialog> {
  bool _cancelled = false, _done = false;
  LanSeasonProgress? _progress;
  LanSeasonResult? _result;
  String? _error;
  @override
  void initState() {
    super.initState();
    unawaited(_start());
  }

  @override
  void dispose() {
    _cancelled = true;
    super.dispose();
  }

  Future<void> _start() async {
    try {
      final result = await widget.link.receiveCompletedSeason(
        widget.drama,
        move: widget.move,
        cancelled: () => _cancelled,
        onProgress: (progress) {
          if (mounted) setState(() => _progress = progress);
        },
      );
      if (mounted) setState(() => _result = result);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
    if (mounted) setState(() => _done = true);
  }

  @override
  Widget build(BuildContext context) {
    final progress = _progress;
    final result = _result;
    return PopScope(
      canPop: _done,
      child: AlertDialog(
        scrollable: true,
        title: Text(
          _done
              ? '整季傳輸結果'
              : widget.move
              ? '整季搬移'
              : '整季複製',
        ),
        content: SizedBox(
          width: 560,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                widget.drama.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
              if (!_done) ...[
                const SizedBox(height: 12),
                LinearProgressIndicator(
                  value: progress != null && progress.total > 0
                      ? ((progress.processed +
                                    (progress.fileBytes > 0
                                        ? progress.bytes / progress.fileBytes
                                        : 0)) /
                                progress.total)
                            .clamp(0, 1)
                      : null,
                ),
                Text(
                  progress == null
                      ? '正在讀取整季完整清單…'
                      : '已處理 ${progress.processed} / ${progress.total} 集',
                ),
                if (progress?.current case final job?)
                  Text(
                    '${episodeStreamLabel(widget.drama.category, job.episode.number, movie: isMovieDrama(widget.drama))} · ${progress!.fileBytes > 0 ? '${storageSize(progress.bytes)} / ${storageSize(progress.fileBytes)}' : '準備與核對中'}',
                  ),
              ],
              if (progress != null && progress.phase.isNotEmpty && !_done)
                Text(progress.phase),
              if (_error != null) Text(_error!),
              if (result != null) ...[
                Text(result.summary),
                const SizedBox(height: 12),
                SizedBox(
                  height: 240,
                  child: ListView.builder(
                    itemCount: result.entries.length,
                    itemBuilder: (_, index) {
                      final entry = result.entries[index];
                      final label = switch (entry.state) {
                        LanSeasonEntryState.copied => '已複製',
                        LanSeasonEntryState.moved => '已搬移',
                        LanSeasonEntryState.retained => '來源刪除未確認',
                        LanSeasonEntryState.skipped => '已略過',
                        LanSeasonEntryState.failed => '失敗',
                      };
                      return ListTile(
                        title: Text(
                          '${episodeStreamLabel(entry.job.drama.category, entry.job.episode.number, movie: isMovieDrama(entry.job.drama))} · $label',
                        ),
                        subtitle: Text(entry.message),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _done
                ? () => Navigator.pop(context)
                : _cancelled
                ? null
                : () => setState(() => _cancelled = true),
            child: Text(
              _done
                  ? '關閉'
                  : _cancelled
                  ? '正在停止…'
                  : '取消傳輸',
            ),
          ),
        ],
      ),
    );
  }
}
