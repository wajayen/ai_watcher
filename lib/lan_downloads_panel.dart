import 'dart:async';
import 'package:flutter/material.dart';
import 'core_bridge.dart';
import 'download_collections.dart';
import 'lan_controller.dart';
import 'local_store.dart';
import 'models.dart';
import 'player_screen.dart';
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
    if (_connection != null) unawaited(_refresh());
  }

  void _changed() {
    if (!mounted) return;
    final connection = _lan?.connection;
    if (!_allowed || connection != _connection) {
      _serial++;
      setState(() {
        _connection = connection;
        _jobs = [];
        _next = '';
        _error = null;
        _loading = false;
      });
      if (_allowed && connection != null) unawaited(_refresh());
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

  Future<void> _refresh({bool more = false}) async {
    final lan = _lan;
    final connection = _connection;
    if (_loading || !_allowed || lan == null || connection == null) return;
    final serial = ++_serial;
    final cursor = more ? _next : '';
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await lan.completedDownloads(after: cursor);
      if (!mounted ||
          serial != _serial ||
          !_allowed ||
          lan.connection != connection)
        return;
      if (page.next.isNotEmpty && (page.next == cursor || page.items.isEmpty)) {
        throw const FormatException('區網影片分頁無效，請重新整理');
      }
      setState(() {
        _jobs = {
          ...{for (final job in more ? _jobs : <DownloadJob>[]) job.id: job},
          for (final job in page.items) job.id: job,
        }.values.toList();
        _next = page.next;
      });
    } catch (error) {
      if (mounted && serial == _serial)
        setState(() => _error = error.toString());
    } finally {
      if (mounted && serial == _serial) setState(() => _loading = false);
    }
  }

  Future<void> _play(DownloadJob job) async {
    if (_opening ||
        !_allowed ||
        _connection == null ||
        _lan?.connection != _connection)
      return;
    _opening = true;
    final episodes =
        _jobs.where((entry) => entry.drama.id == job.drama.id).toList()
          ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
    final index = episodes.indexWhere((entry) => entry.id == job.id);
    final watch = widget.store.watched(job.drama.id);
    try {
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
      _opening = false;
      if (mounted) unawaited(_refresh());
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!_allowed) return const Center(child: Text('目前使用者無權存取下載影片'));
    final remote = _connection;
    if (remote == null)
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('請先在裝置互聯連線，連線後可瀏覽並播放對方已完成的下載影片。'),
        ),
      );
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
              hintText: '搜尋已載入的區網影片',
            ),
          ),
        ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
        Expanded(
          child: ListView(
            children: [
              for (final collection in collections)
                Card(
                  child: ExpansionTile(
                    leading: const Icon(Icons.lan_outlined),
                    title: Text(collection.drama.title),
                    subtitle: Text('${collection.jobs.length} 集 · 區網影片'),
                    children: [
                      for (final job in collection.jobs)
                        ListTile(
                          leading: const Icon(Icons.lan_outlined),
                          title: Text('第 ${job.episode.number} 集'),
                          subtitle: Text(
                            '${storageSize(job.bytes)} · ${remote.peer.name}',
                          ),
                          trailing: const Icon(Icons.play_circle_outline),
                          onTap: _opening ? null : () => _play(job),
                        ),
                    ],
                  ),
                ),
              if (_jobs.isEmpty && !_loading && _error == null)
                const Padding(
                  padding: EdgeInsets.all(24),
                  child: Text('對方尚無可分享的已完成下載影片'),
                ),
              if (_next.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: TextButton.icon(
                    onPressed: _loading ? null : () => _refresh(more: true),
                    icon: const Icon(Icons.expand_more),
                    label: const Text('載入更多區網影片'),
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
