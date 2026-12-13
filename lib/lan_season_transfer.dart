import 'models.dart';
import 'episode_order.dart';

class LanFileTransferReceipt {
  const LanFileTransferReceipt(this.message, {this.sourceRemoved = false});
  final String message;
  final bool sourceRemoved;
}

enum LanSeasonEntryState { copied, moved, retained, skipped, failed }

class LanSeasonEntry {
  const LanSeasonEntry(this.job, this.state, this.message);
  final DownloadJob job;
  final LanSeasonEntryState state;
  final String message;
}

class LanSeasonProgress {
  const LanSeasonProgress({
    required this.processed,
    required this.total,
    required this.current,
    this.bytes = 0,
    this.fileBytes = 0,
    this.phase = '',
  });
  final int processed, total, bytes, fileBytes;
  final DownloadJob? current;
  final String phase;
}

class LanSeasonResult {
  LanSeasonResult(
    Iterable<LanSeasonEntry> entries,
    this.total,
    this.stopped, {
    this.notice,
  }) : entries = List.unmodifiable(entries);
  final List<LanSeasonEntry> entries;
  final int total;
  final bool stopped;
  final String? notice;
  int count(LanSeasonEntryState state) =>
      entries.where((entry) => entry.state == state).length;
  String get summary =>
      '${notice == null ? '' : '$notice\n'}${stopped ? '已停止' : '處理完成'}：複製 ${count(LanSeasonEntryState.copied)} 集、搬移 ${count(LanSeasonEntryState.moved)} 集、本機已保存但來源刪除未確認 ${count(LanSeasonEntryState.retained)} 集、略過 ${count(LanSeasonEntryState.skipped)} 集、失敗 ${count(LanSeasonEntryState.failed)} 集、未處理 ${total - entries.length} 集。';
}

String _episodeKey(DownloadJob job) =>
    '${job.drama.id}\u0000${job.episode.id.isEmpty ? 'number:${job.episode.number}' : 'id:${job.episode.id}'}';

Future<LanSeasonResult> transferSeasonFiles(
  List<DownloadJob> jobs, {
  required List<DownloadJob> local,
  Future<void> Function(LanSeasonEntry)? checkpoint,
  required bool move,
  required bool Function() current,
  required void Function(LanSeasonProgress) onProgress,
  required Future<LanFileTransferReceipt> Function(
    DownloadJob,
    void Function(int, int),
  )
  receive,
}) async {
  final entries = <LanSeasonEntry>[];
  final existing = local
      .where((job) => !job.lanPending)
      .map(_episodeKey)
      .toSet();
  final sorted = jobs.toList();
  sortEpisodeItems(sorted, (job) => job.episode);
  final seen = <String>{};
  for (final job in sorted) {
    if (!job.completed ||
        job.episode.number < 1 ||
        job.drama.id != sorted.first.drama.id ||
        !seen.add(_episodeKey(job))) {
      throw const FormatException('整季分集清單無效或重複');
    }
  }
  void progress(DownloadJob? job, [int bytes = 0, int total = 0]) => onProgress(
    LanSeasonProgress(
      processed: entries.length,
      total: sorted.length,
      current: job,
      bytes: bytes,
      fileBytes: total,
    ),
  );
  for (final job in sorted) {
    if (!current()) break;
    progress(job);
    if (existing.contains(_episodeKey(job))) {
      entries.add(
        LanSeasonEntry(
          job,
          LanSeasonEntryState.skipped,
          '本機已有此集資料或下載工作，略過並保留來源；不會覆寫。',
        ),
      );
    } else {
      try {
        final receipt = await receive(
          job,
          (bytes, total) => progress(job, bytes, total),
        );
        existing.add(_episodeKey(job));
        entries.add(
          LanSeasonEntry(
            job,
            !move
                ? LanSeasonEntryState.copied
                : receipt.sourceRemoved
                ? LanSeasonEntryState.moved
                : LanSeasonEntryState.retained,
            receipt.message,
          ),
        );
      } catch (error) {
        entries.add(
          LanSeasonEntry(job, LanSeasonEntryState.failed, error.toString()),
        );
      }
    }
    if (checkpoint != null) await checkpoint(entries.last);
    progress(null);
  }
  return LanSeasonResult(
    entries,
    sorted.length,
    entries.length < sorted.length,
  );
}
