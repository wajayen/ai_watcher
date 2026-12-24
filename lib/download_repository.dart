import 'app_failure.dart';
import 'download_collections.dart';
import 'models.dart';

class BatchSearchDownloadSummary {
  const BatchSearchDownloadSummary({
    required this.added,
    required this.dramas,
    this.failed = const <String>[],
    this.warnings = const <String>[],
  });
  final int added;
  final int dramas;
  final List<String> failed;
  final List<String> warnings;
}
mixin DownloadRepository {
  Future<Map<String, dynamic>> downloadTransfer(
    String command, {
    String id = '',
    DownloadJob? job,
    Map<String, dynamic> transfer = const {},
  }) async => throw AppFailure('請更新兩端應用後再傳輸');
  Future<void> prepareExit() async {}
  String get downloadSaveWarning => '';
  bool get canRepairDownloadIndex => false;
  Future<void> repairDownloadIndex() async => throw AppFailure('沒有可保存的救援索引');
  bool get downloadSavePending => false;
  Future<Map<String, dynamic>> storage() async => {};
  Future<String> downloadDirectory() async =>
      (await storage())['directory'] as String? ?? '';
  Future<void> moveDownloads(String directory) async =>
      throw AppFailure('目前環境不支援移轉');
  Future<int> workLease(String id, String command) async => 0;
  Future<Map<String, dynamic>> downloadMP4(
    String command, {
    required String id,
    String session = '',
  }) async => {};
  Future<void> failDownloadMP4(
    String id,
    String session,
    String message,
  ) async {
    await downloadMP4('fail', id: id, session: session);
  }

  Future<Map<String, dynamic>> claimNextDownloadMP4() async {
    final jobs =
        (await downloads()).where((job) => job.state == 'processing').toList()
          ..sort((a, b) => a.created.compareTo(b.created));
    for (final job in jobs) {
      final plan = await downloadMP4('begin', id: job.id);
      if (plan['session'] is String) {
        return plan;
      }
    }
    return {};
  }

  Future<void> reportDownloadMP4Progress(
    String id,
    String session,
    double progress, {
    String phase = '封裝',
  }) async {}
  bool get supportsDownloads => false;
  Future<List<DownloadJob>> downloads() async => [];
  Future<int> enqueueDownloads(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) async => throw AppFailure('目前環境不支援下載');
  Future<BatchSearchDownloadSummary> batchSearchDownload(
    String source,
    String query, {
    int quality = 0,
    bool force = false,
  }) async => throw AppFailure('目前環境不支援批量搜索下載');
  Future<void> controlDownloads(String command, {String id = ''}) async {}
  Future<DownloadBatchResult> controlDownloadBatch(
    String command,
    List<String> ids, {
    Map<String, String> expectedVersions = const {},
  }) async {
    if (expectedVersions.isNotEmpty) {
      throw AppFailure('目前環境不支援驗證後清理原分集');
    }
    final completed = <String>[], failures = <String, String>{};
    for (final id in ids.toSet()) {
      try {
        await controlDownloads(command, id: id);
        completed.add(id);
      } catch (error) {
        failures[id] = error.toString();
      }
    }
    return DownloadBatchResult(completed: completed, failures: failures);
  }

  Future<int> updateDownloadCollection(
    DramaDetail detail,
    List<Episode> episodes, {
    int quality = 0,
  }) => enqueueDownloads(detail, episodes, quality: quality);
}


