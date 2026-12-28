import 'lan_season_transfer_button.dart';
import 'lan_file_transfer_button.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'movie_stream.dart';
import 'core_bridge.dart';
import 'lan_controller.dart';
import 'local_store.dart';
import 'models.dart';
import 'player_screen.dart';
import 'settings_screen.dart' show storageSize;

typedef _LanTitle = ({Drama drama, int count, int bytes});

class LanIndexedDownloadsPanel extends StatefulWidget {
  const LanIndexedDownloadsPanel({
    super.key,
    required this.link,
    required this.connection,
    required this.repository,
    required this.store,
  });
  final LanController link;
  final LanConnection connection;
  final AppRepository repository;
  final LocalStore store;
  @override
  State<LanIndexedDownloadsPanel> createState() =>
      _LanIndexedDownloadsPanelState();
}

class _LanIndexedDownloadsPanelState extends State<LanIndexedDownloadsPanel> {
  final _search = TextEditingController();
  final _titles = <String, _LanTitle>{};
  final _episodes = <String, List<DownloadJob>>{};
  final _loads = <String, Future<void>>{};
  final _errors = <String, String>{};
  bool _loading = false, _opening = false;
  String _snapshot = '';
  String? _error;
  int _serial = 0;
  late final int _epoch = widget.store.profileEpoch;
  bool get _valid =>
      mounted &&
      widget.link.connection == widget.connection &&
      widget.store.profileEpoch == _epoch &&
      widget.store.canDownload;

  @override
  void initState() {
    super.initState();
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _serial++;
    _search.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (_loading || !_valid) return;
    final serial = ++_serial;
    setState(() {
      _loading = true;
      _error = null;
      _snapshot = '';
      _titles.clear();
      _episodes.clear();
      _loads.clear();
      _errors.clear();
    });
    String cursor = '';
    try {
      do {
        final page = await widget.link.readIndexedDownloads(
          snapshot: _snapshot,
          after: cursor,
        );
        if (!_valid || serial != _serial) return;
        final snapshot = lanText(page['snapshot'], 32);
        final next = lanText(page['next'], 512, empty: true);
        if (_snapshot.isNotEmpty && snapshot != _snapshot ||
            next.isNotEmpty && next.compareTo(cursor) <= 0) {
          throw const FormatException('區網索引分頁無效');
        }
        final titles = <String, _LanTitle>{};
        for (final row in page['items'] as List) {
          final value = lanMap(row);
          final drama = lanDrama(value['drama']);
          final count = intValue(value['count']),
              bytes = intValue(value['bytes']);
          if (count < 1 ||
              bytes < 0 ||
              !widget.store.allowsSource(drama.source) ||
              !widget.connection.sources.contains(drama.source)) {
            throw const FormatException('區網劇目資料無效');
          }
          titles[drama.id] = (drama: drama, count: count, bytes: bytes);
        }
        if (next.isNotEmpty && titles.isEmpty) {
          throw const FormatException('區網索引分頁沒有資料');
        }
        setState(() {
          _snapshot = snapshot;
          _titles.addAll(titles);
        });
        cursor = next;
        if (cursor.isNotEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } while (cursor.isNotEmpty && _valid && serial == _serial);
    } catch (error) {
      if (_valid && serial == _serial) {
        setState(() => _error = error.toString());
      }
    } finally {
      if (mounted && serial == _serial) setState(() => _loading = false);
    }
  }

  Future<void> _loadTitle(_LanTitle title) {
    if (_episodes.containsKey(title.drama.id)) return Future<void>.value();
    if (_loads[title.drama.id] case final pending?) return pending;
    final serial = _serial;
    late final Future<void> pending;
    pending = _readEpisodes(title, serial).whenComplete(() {
      if (identical(_loads[title.drama.id], pending)) {
        _loads.remove(title.drama.id);
      }
      if (_valid && serial == _serial) setState(() {});
    });
    _loads[title.drama.id] = pending;
    return pending;
  }

  Future<void> _readEpisodes(_LanTitle title, int serial) async {
    final snapshot = _snapshot;
    if (!_valid || snapshot.isEmpty) return;
    final jobs = <String, DownloadJob>{};
    String cursor = '';
    _errors.remove(title.drama.id);
    try {
      do {
        final page = await widget.link.readIndexedDownloads(
          snapshot: snapshot,
          after: cursor,
          dramaId: title.drama.id,
        );
        if (!_valid || serial != _serial) return;
        if (page['snapshot'] != snapshot) {
          throw const FormatException('區網目錄已變更');
        }
        final next = lanText(page['next'], 512, empty: true);
        final before = jobs.length;
        for (final raw in page['items'] as List) {
          final row = lanMap(raw);
          final drama = lanDrama(row['drama']);
          final job = DownloadJob.fromJson({...row, 'drama': drama.toJson()});
          lanText(job.id, 512);
          if (drama.id != title.drama.id ||
              !job.completed ||
              job.episode.number < 1) {
            throw const FormatException('區網分集資料無效');
          }
          jobs[job.id] = job;
        }
        if (next.isNotEmpty &&
            (next.compareTo(cursor) <= 0 || jobs.length == before)) {
          throw const FormatException('區網分集分頁無效');
        }
        cursor = next;
        if (cursor.isNotEmpty) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      } while (cursor.isNotEmpty && _valid && serial == _serial);
      if (!_valid || serial != _serial) return;
      if (jobs.length != title.count) {
        throw const FormatException('區網分集數量不一致，請重新整理');
      }
      setState(() {
        _episodes[title.drama.id] = jobs.values.toList()
          ..sort((a, b) => a.episode.number.compareTo(b.episode.number));
      });
    } catch (error) {
      if (_valid && serial == _serial) {
        setState(() => _errors[title.drama.id] = error.toString());
      }
    }
  }

  Future<void> _play(_LanTitle title, DownloadJob job) async {
    if (_opening || !_valid) return;
    setState(() => _opening = true);
    try {
      await _loadTitle(title);
      if (!mounted || !_valid) return;
      final jobs = _episodes[title.drama.id];
      if (jobs == null) return;
      final index = jobs.indexWhere((entry) => entry.id == job.id);
      if (index < 0) return;
      final watch = widget.store.watched(title.drama.id);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => PlayerScreen(
            detail: DramaDetail(
              title.drama,
              jobs.map((entry) => entry.episode).toList(),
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
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final query = _search.text.trim().toLowerCase();
    final titles = _titles.values
        .where((entry) => entry.drama.title.toLowerCase().contains(query))
        .toList();
    return Column(
      children: [
        ListTile(
          leading: const Icon(Icons.lan_outlined),
          title: Text('區網影片 · ${widget.connection.peer.name}'),
          subtitle: Text(
            '${_titles.length} 部 · ${_titles.values.fold<int>(0, (sum, title) => sum + title.count)} 集已完成',
          ),
          trailing: IconButton(
            tooltip: '重新整理劇目索引',
            onPressed: _loading || _opening ? null : _refresh,
            icon: const Icon(Icons.refresh_rounded),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              prefixIcon: Icon(Icons.search),
              hintText: '搜尋區網劇名',
            ),
          ),
        ),
        if (widget.connection.mediaTransport < 2)
          const Padding(
            padding: EdgeInsets.all(8),
            child: Text('對方版本不支援加密影片串流，請更新兩端應用後播放區網影片。'),
          ),
        if (_loading) const LinearProgressIndicator(),
        if (_error != null)
          Padding(padding: const EdgeInsets.all(8), child: Text(_error!)),
        Expanded(
          child: ListView.builder(
            itemCount: titles.length + 1,
            itemBuilder: (_, index) {
              if (index == titles.length) {
                return _titles.isEmpty && !_loading
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('尚無可分享影片，或請重新整理索引'),
                      )
                    : const SizedBox.shrink();
              }
              final title = titles[index], id = title.drama.id;
              final jobs = _episodes[id];
              return Card(
                key: ValueKey(id),
                child: ExpansionTile(
                  key: PageStorageKey(
                    'indexed:${widget.connection.peer.id}:$id',
                  ),
                  leading: const Icon(Icons.lan_outlined),
                  title: Row(
                    children: [
                      Expanded(child: Text(title.drama.title)),
                      LanSeasonTransferButton(
                        link: widget.link,
                        drama: title.drama,
                        onChanged: () => unawaited(_refresh()),
                      ),
                    ],
                  ),
                  subtitle: Text(
                    '${title.count} 集 · ${storageSize(title.bytes)}',
                  ),
                  onExpansionChanged: (expanded) {
                    if (expanded) {
                      unawaited(_loadTitle(title));
                      setState(() {});
                    }
                  },
                  children: [
                    if (_loads.containsKey(id)) const LinearProgressIndicator(),
                    if (_errors[id] case final error?)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: Text(error),
                      ),
                    if (_errors.containsKey(id))
                      TextButton(
                        onPressed: () {
                          unawaited(_loadTitle(title));
                          setState(() {});
                        },
                        child: const Text('重試讀取分集'),
                      ),
                    if (jobs != null)
                      for (final job in jobs)
                        ListTile(
                          leading: const Icon(Icons.lan_outlined),
                          title: Text(
                            episodeStreamLabel(
                              title.drama.category,
                              job.episode.number,
                              movie: isMovieDrama(title.drama),
                            ),
                          ),
                          subtitle: Text(storageSize(job.bytes)),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.play_circle_outline),
                              LanFileTransferButton(
                                link: widget.link,
                                job: job,
                                onChanged: () => unawaited(_refresh()),
                              ),
                            ],
                          ),
                          onTap: _opening ? null : () => _play(title, job),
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
