import 'lan_season_transfer_button.dart';
import 'lan_file_transfer_button.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'movie_stream.dart';
import 'core_bridge.dart';
import 'download_collections.dart';
import 'lan_controller.dart';
import 'local_store.dart';
import 'models.dart';
import 'player_screen.dart';
import 'lan_indexed_downloads_panel.dart';
import 'settings_screen.dart' show storageSize;

class LanDownloadsPanel extends StatefulWidget {
  const LanDownloadsPanel({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;
  @override
  State<LanDownloadsPanel> createState() => _LanDownloadsPanelState();
}

class _LanDownloadsPanelState extends State<LanDownloadsPanel> {
  LanController? _lan;
  LanConnection? _connection;
  final _search = TextEditingController();
  List<DownloadJob> _jobs = [];
  String _next = '';
  String? _error;
  bool _loading = false, _opening = false;
  int _serial = 0;
  Future<void>? _catalogLoad;
  late final int _epoch = widget.store.profileEpoch;
  bool get _allowed =>
      widget.store.profileEpoch == _epoch && widget.store.canDownload;

  @override
  void initState() {
    super.initState();
    _lan = LanController.current;
    _lan?.addListener(_changed);
    widget.store.addListener(_changed);
    _connection = _lan?.connection;
    if (_connection != null && _connection!.mediaCatalog < 2) {
      unawaited(_refresh());
    }
  }

  void _changed() {
    if (!mounted) return;
    final connection = _lan?.connection;
    if (!_allowed || connection != _connection) {
      _serial++;
      _catalogLoad = null;
      setState(() {
        _connection = connection;
        _jobs = [];
        _next = '';
        _error = null;
        _loading = false;
      });
      if (_allowed && connection != null && connection.mediaCatalog < 2) {
        unawaited(_refresh());
      }
    }
  }

  @override
  void dispose() {
    _serial++;
    _lan?.removeListener(_changed);
    widget.store.removeListener(_changed);
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh({bool resume = false}) {
    if (_catalogLoad != null) return _catalogLoad!;
    late final Future<void> pending;
    pending = _loadCatalog(resume: resume).whenComplete(() {
      if (identical(_catalogLoad, pending)) _catalogLoad = null;
    });
    _catalogLoad = pending;
    return pending;
  }

  Future<void> _loadCatalog({required bool resume}) async {
    final lan = _lan;
    final connection = _connection;
    if (_loading || !_allowed || lan == null || connection == null) return;
    final serial = ++_serial;
    var cursor = resume ? _next : '';
    final jobs = <String, DownloadJob>{
      if (resume)
        for (final job in _jobs) job.id: job,
    };
    final cursors = <String>{};
    bool current() =>
        mounted &&
        serial == _serial &&
        _allowed &&
        lan.connection == connection;
    setState(() {
      _loading = true;
      _error = null;
      if (!resume) _next = '';
    });
    try {
      while (current()) {
        if (!cursors.add(cursor)) throw const FormatException('區網影片分頁重複，請重新整理');
        final page = await lan.completedDownloads(after: cursor);
        if (!current()) return;
        final before = jobs.length;
        for (final job in page.items) {
          jobs[job.id] = job;
        }
        if (page.next.isNotEmpty &&
            (page.next.compareTo(cursor) <= 0 || jobs.length == before)) {
          throw const FormatException('區網影片分頁無效，請重新整理');
        }
        setState(() {
          _jobs = jobs.values.toList();
          _next = page.next;
        });
        if (page.next.isEmpty) break;
        cursor = page.next;
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    } catch (error) {
      if (current()) setState(() => _error = error.toString());
    } finally {
      if (mounted && serial == _serial) setState(() => _loading = false);
    }
  }

  Future<void> _play(DownloadJob job) async {
    if (_opening ||
        !_allowed ||
        _connection == null ||
        _lan?.connection != _connection) {
      return;
    }
    final connection = _connection;
    setState(() => _opening = true);
    try {
      final loading = _catalogLoad;
      if (loading != null) await loading;
      if (!mounted || !_allowed || _lan?.connection != connection) return;
      if (_error != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('分集尚未載入完成，請先重試載入')));
        return;
      }
      final episodes =
          _jobs.where((entry) => entry.drama.id == job.drama.id).toList()
            ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
      final index = episodes.indexWhere((entry) => entry.id == job.id);
      if (index < 0) return;
      final watch = widget.store.watched(job.drama.id);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            detail: DramaDetail(
              job.drama,
              episodes.map((entry) => entry.episode).toList(),
            ),
            initialIndex: index,
            initialPosition:
                watch?.episode == job.episode.number && !watch!.finished
                ? watch.position
                : 0,
            repository: widget.repository,
            store: widget.store,
            localOnly: true,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _opening = false);
        unawaited(_refresh());
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) return const Center(child: Text('目前使用者無權存取下載影片'));
    final remote = _connection;
    if (remote == null) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('請先在裝置互聯連線，連線後可瀏覽並播放對方已完成的下載影片。'),
        ),
      );
    }
    if (remote.mediaCatalog >= 2) {
      return LanIndexedDownloadsPanel(
        key: ObjectKey(remote),
        link: _lan!,
        connection: remote,
        repository: widget.repository,
        store: widget.store,
      );
    }
    final collections = downloadCollections(
      _jobs,
      query: _search.text,
      filter: 'completed',
    );
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: Text('區網影片 · ${remote.peer.name}'),
          subtitle: const Text('點選分集直接播放；本機已有檔案時優先使用本機影片'),
          trailing: IconButton(
            tooltip: '重新整理區網影片',
            onPressed: _loading ? null : () => _refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search_rounded),
              hintText: '搜尋區網影片',
            ),
          ),
        ),
        if (_loading) ...[
          const LinearProgressIndicator(),
          Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              _opening ? '正在補齊分集，完成後開始播放' : '已載入 ${_jobs.length} 集，正在自動補齊其餘分集…',
            ),
          ),
        ],
        if (_error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
        Expanded(
          child: ListView.builder(
            itemCount: collections.length + 1,
            itemBuilder: (context, index) {
              if (index == collections.length) {
                if (_error != null && !_loading) {
                  return Padding(
                    padding: const EdgeInsets.all(12),
                    child: TextButton.icon(
                      onPressed: () => _refresh(resume: _next.isNotEmpty),
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('重試載入分集'),
                    ),
                  );
                }
                if (_jobs.isEmpty && !_loading) {
                  return const Padding(
                    padding: EdgeInsets.all(24),
                    child: Text('對方尚無可分享的已完成下載影片'),
                  );
                }
                return const SizedBox.shrink();
              }
              final collection = collections[index];
              return Card(
                key: ValueKey(collection.drama.id),
                child: ExpansionTile(
                  key: PageStorageKey(
                    'lan:${remote.peer.id}:${collection.drama.id}',
                  ),
                  leading: const Icon(Icons.lan_outlined),
                  title: Row(
                    children: [
                      Expanded(child: Text(collection.drama.title)),
                      LanSeasonTransferButton(
                        link: _lan!,
                        drama: collection.drama,
                        onChanged: () => unawaited(_refresh()),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    '${collection.jobs.length} 集 · ${_loading ? '自動補齊中' : '區網影片'}',
                  ),
                  children: [
                    for (final job in collection.jobs)
                      ListTile(
                        leading: const Icon(Icons.lan_outlined),
                        title: Text(
                          episodeStreamLabel(
                            job.drama.category,
                            job.episode.number,
                            movie: isMovieDrama(job.drama),
                          ),
                        ),
                        subtitle: Text(
                          '${storageSize(job.bytes)} · ${remote.peer.name}',
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.play_circle_outline),
                            LanFileTransferButton(
                              link: _lan!,
                              job: job,
                              onChanged: () => unawaited(_refresh()),
                            ),
                          ],
                        ),
                        onTap: _opening ? null : () => _play(job),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
