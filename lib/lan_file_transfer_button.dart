import 'dart:async';
import 'package:flutter/material.dart';
import 'movie_stream.dart';
import 'lan_controller.dart';
import 'models.dart';
import 'settings_screen.dart' show storageSize;

class LanFileTransferButton extends StatelessWidget {
  const LanFileTransferButton({
    super.key,
    required this.link,
    required this.job,
    this.onChanged,
  });
  final LanController link;
  final DownloadJob job;
  final VoidCallback? onChanged;

  Future<void> _transfer(BuildContext context, bool move) async {
    final approved = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(move ? '搬移到本機？' : '複製到本機？'),
        content: Text(
          '${job.drama.title} · ${episodeStreamLabel(job.drama.category, job.episode.number, movie: isMovieDrama(job.drama))}\n${move ? '本機完整保存並核對成功後，才刪除對方檔案。' : '對方檔案會保留。'}\n同集成品不會被覆寫；中斷時保留來源與暫存，再次操作可接續傳輸。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(move ? '搬移' : '複製'),
          ),
        ],
      ),
    );
    if (approved != true || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _TransferDialog(link: link, job: job, move: move),
    );
    if (context.mounted) onChanged?.call();
  }

  @override
  Widget build(BuildContext context) => PopupMenuButton<bool>(
    tooltip: (link.connection?.fileTransfer ?? 0) >= 1
        ? '複製或搬移影片'
        : '請更新兩端應用以傳輸影片',
    enabled: (link.connection?.fileTransfer ?? 0) >= 1,
    icon: const Icon(Icons.drive_file_move_outline),
    onSelected: (move) => unawaited(_transfer(context, move)),
    itemBuilder: (_) => const [
      PopupMenuItem(value: false, child: Text('複製到本機')),
      PopupMenuItem(value: true, child: Text('搬移到本機')),
    ],
  );
}

class _TransferDialog extends StatefulWidget {
  const _TransferDialog({
    required this.link,
    required this.job,
    required this.move,
  });
  final LanController link;
  final DownloadJob job;
  final bool move;
  @override
  State<_TransferDialog> createState() => _TransferDialogState();
}

class _TransferDialogState extends State<_TransferDialog> {
  bool _cancelled = false, _done = false;
  int _bytes = 0, _total = 0;
  String _phase = '準備傳輸';
  String? _message;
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
    String message;
    try {
      message = await widget.link.receiveCompletedFile(
        widget.job,
        move: widget.move,
        cancelled: () => _cancelled,
        onPhase: (phase) {
          if (mounted) {
            setState(() {
              _phase = phase;
              _bytes = 0;
              _total = 0;
            });
          }
        },
        onProgress: (bytes, total) {
          if (mounted) {
            setState(() {
              _bytes = bytes;
              _total = total;
            });
          }
        },
      );
    } catch (error) {
      message = error.toString();
    }
    if (mounted) {
      setState(() {
        _message = message;
        _done = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _done,
    child: AlertDialog(
      scrollable: true,
      title: Text(
        _done
            ? '傳輸結果'
            : widget.move
            ? '搬移到本機'
            : '複製到本機',
      ),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '${widget.job.drama.title} · ${episodeStreamLabel(widget.job.drama.category, widget.job.episode.number, movie: isMovieDrama(widget.job.drama))}',
          ),
          if (!_done) ...[
            Text(_phase),
            const SizedBox(height: 16),
            LinearProgressIndicator(
              value: _total > 0 ? (_bytes / _total).clamp(0, 1) : null,
            ),
            Text(
              _total > 0
                  ? '${storageSize(_bytes)} / ${storageSize(_total)}'
                  : '正在準備與核對檔案…',
            ),
          ],
          if (_message != null) Text(_message!),
        ],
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
