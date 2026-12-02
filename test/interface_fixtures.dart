import 'dart:async';

import 'package:duanju_app/models.dart';

import 'fixtures.dart';

class InterfaceRepository extends FixtureRepository {
  Completer<CatalogPage>? pendingCatalog;
  final commands = <String>[];
  List<DownloadJob> jobs = [];

  InterfaceRepository() {
    final drama = dramas('hongguo').first;
    jobs = [
      for (final entry in ['downloading', 'paused', 'completed'].indexed)
        DownloadJob(
          id: 'task-${entry.$1}',
          drama: drama,
          episode: Episode({'currentEpisode': entry.$1 + 1}, entry.$1 + 1),
          state: entry.$2,
          bytes: 1024 * 1024 * (entry.$1 + 1),
          total: 4 * 1024 * 1024,
          progress: .5,
          actualQuality: 1080,
        ),
    ];
  }

  List<Drama> dramas(String source) => [
    Drama(id: '$source:1', source: source, title: '短標題', episodes: 12),
    Drama(
      id: '$source:2',
      source: source,
      title: '這是用於檢查兩行標題與海報對齊的合成短劇',
      category: '合成分類',
      episodes: 30,
    ),
    Drama(
      id: '$source:3',
      source: source,
      title: '會員合成劇',
      category: '用於檢查長分類文字的顯示範圍',
      vip: true,
    ),
  ];

  @override
  Future<CatalogPage> catalog(
    String source, {
    int page = 1,
    String query = '',
    String category = '',
    bool force = false,
  }) async {
    requests.add(source);
    pages.add(page);
    forced.add(force);
    return pendingCatalog == null
        ? CatalogPage(dramas(source), page: page)
        : await pendingCatalog!.future;
  }

  @override
  bool get supportsDownloads => true;

  @override
  Future<List<DownloadJob>> downloads() async => List.of(jobs);

  @override
  Future<void> controlDownloads(String command, {String id = ''}) async {
    commands.add('$command:$id');
    jobs = [
      for (final job in jobs)
        if (command != 'remove' || job.id != id)
          DownloadJob(
            id: job.id,
            drama: job.drama,
            episode: job.episode,
            state:
                (command == 'pauseAll' || command == 'pause' && job.id == id) &&
                    job.active
                ? 'paused'
                : (command == 'resumeAll' ||
                          command == 'resume' && job.id == id) &&
                      job.resumable
                ? 'queued'
                : job.state,
            bytes: job.bytes,
            total: job.total,
            progress: job.progress,
            actualQuality: job.actualQuality,
          ),
    ];
  }
}
