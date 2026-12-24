import sys, pathlib
sys.stdout.reconfigure(encoding='utf-8')
p = pathlib.Path('lib/detail_screen.dart')
raw = p.read_bytes()
nl = '\r\n' if b'\r\n' in raw else '\n'
s = raw.decode('utf-8').replace('\r\n', '\n')

old1 = """    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(error.toString())));
      }
    }
  }
"""
assert s.count(old1) == 1, f'anchor1 count={s.count(old1)}'
new1 = old1 + """
  Future<void> _downloadAll() async {
    final detail = _detail;
    if (detail == null ||
        !widget.repository.sourceCapabilities(detail.drama.source).downloads ||
        !widget.store.canDownload ||
        _profileEpoch != widget.store.profileEpoch) {
      return;
    }
    final preferences = widget.store.downloadPreferences;
    final episodes = detail.episodes
        .where((episode) => preferences.includeVip || !episode.vip)
        .take(500)
        .toList();
    if (episodes.isEmpty) {
      return;
    }
    try {
      final added = await widget.repository.enqueueDownloads(
        detail,
        episodes,
        quality: preferences.quality,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(added == 0
              ? '整季集數已在下載列表中'
              : '整季已加入 $added 集（上限 500），已有工作會自動略過'),
          action: SnackBarAction(
            label: '查看',
            onPressed: () {
              Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => DownloadsScreen(
                    repository: widget.repository,
                    store: widget.store,
                  ),
                ),
              );
            },
          ),
        ),
      );
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(error.toString())),
        );
      }
    }
  }
"""

old2 = """                        IconButton.filledTonal(
                          tooltip: '下載選集',
                          onPressed: allowed && !_loading && episodes.isNotEmpty
                              ? _download
                              : null,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(52, 52),
                          ),
                          icon: const Icon(Icons.download_rounded),
                        ),
                        const SizedBox(width: 12),
"""
assert s.count(old2) == 1, f'anchor2 count={s.count(old2)}'
new2 = """                        IconButton.filledTonal(
                          key: const ValueKey('download-season'),
                          tooltip: '整季下載',
                          onPressed: allowed && !_loading && episodes.isNotEmpty
                              ? _downloadAll
                              : null,
                          style: IconButton.styleFrom(
                            minimumSize: const Size(52, 52),
                          ),
                          icon: const Icon(Icons.cloud_download_rounded),
                        ),
                        const SizedBox(width: 8),
""" + old2

s = s.replace(old1, new1).replace(old2, new2)
out = s.replace('\n', nl) if nl == '\r\n' else s
p.write_bytes(out.encode('utf-8'))
print('patched detail_screen.dart')
