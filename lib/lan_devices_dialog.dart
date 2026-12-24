import 'dart:async';

import 'package:flutter/material.dart';

import 'lan_device_icon.dart';
import 'lan_controller.dart';

class LanDevicesDialog extends StatefulWidget {
  const LanDevicesDialog({
    super.key,
    required this.controller,
    required this.change,
  });
  final LanController controller;
  final bool change;
  @override
  State<LanDevicesDialog> createState() => _LanDevicesDialogState();
}

class _LanDevicesDialogState extends State<LanDevicesDialog> {
  final _address = TextEditingController();
  bool _busy = false;
  bool _manual = false;
  bool _selected = false;
  LanPeer? _target;
  bool _closing = false;
  String? _error;
  late final int _epoch;
  LanController get link => widget.controller;

  @override
  void initState() {
    super.initState();
    _epoch = link.store.profileEpoch;
    link.addListener(_changed);
    unawaited(_start());
  }

  Future<void> _start() async {
    try {
      await link.ensureEnabled();
      if (widget.change) await link.refreshConnection();
      _changed();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  String _subtitle(LanController link, LanPeer peer) {
    final preview = link.peerCatalog(peer);
    if (preview != null && preview.ok) {
      return '目錄預譓：${preview.total} 部';
    }
    if (preview != null && !preview.ok) {
      return '目錄預譓失敗：${preview.message}';
    }
    return link.connection?.peer.id == peer.id
        ? '已蹿連'
        : link.peers.any((found) => found.id == peer.id)
        ? '可蹿連'
        : '上次蹿連的裝置';
  }


  void _changed() {
    if (!mounted) return;
    if (link.store.profileEpoch != _epoch || link.store.locked) {
      if (!_closing) {
        _closing = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) Navigator.pop(context);
        });
      }
      return;
    }
    final remote = link.connection;
    if (remote != null &&
        (_selected
            ? remote.peer.id == _target?.id && remote.peer.pin == _target?.pin
            : !widget.change) &&
        !_closing) {
      _closing = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.pop(context, remote);
      });
    }
    setState(() {});
  }

  Future<void> _connect(LanPeer? peer) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
      _selected = true;
      _target = peer;
    });
    try {
      if (_epoch != link.store.profileEpoch || link.store.locked) {
        throw StateError('目前使用者已變更');
      }
      final selected = peer ?? await link.probe(_address.text);
      if (!mounted || _epoch != link.store.profileEpoch || link.store.locked) {
        return;
      }
      _target = selected;
      await link.connect(selected);
      _changed();
    } catch (error) {
      if (mounted) {
        setState(() {
          _error = error.toString();
          _selected = false;
          _target = null;
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _forget(LanPeer peer) async {
    if (_busy || _epoch != link.store.profileEpoch || link.store.locked) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await link.forget(peer);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    link.removeListener(_changed);
    _address.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final peers = [...link.peers];
    final remembered = link.remembered;
    if (remembered != null && !peers.any((peer) => peer.id == remembered.id)) {
      peers.add(remembered);
    }
    return SafeArea(
      top: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 12, 8),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    widget.change ? '切換裝置' : '連線裝置',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  tooltip: '重新搜尋',
                  onPressed: _busy ? null : link.refreshConnection,
                  icon: const Icon(Icons.refresh_rounded),
                ),
                IconButton(
                  tooltip: '關閉',
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
            ),
          ),
          if (link.connecting || _busy) const LinearProgressIndicator(),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              children: [
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 8),
                  child: Text('只找到一台裝置時會自動連線；多台時請選擇接收裝置，對方無須確認。'),
                ),
                if (peers.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 28),
                    child: Column(
                      children: [
                        const Icon(Icons.wifi_find_rounded, size: 48),
                        const SizedBox(height: 12),
                        Text(link.receiving ? '正在尋找同一網路中的裝置' : '正在開啟裝置互聯'),
                        const SizedBox(height: 8),
                        const Text(
                          '請讓另一台裝置也開啟裝置互聯；連線後切換背景仍會保持連線。',
                          textAlign: TextAlign.center,
                        ),
                      ],
                    ),
                  ),
                for (final peer in peers)
                  Card(
                    child: ListTile(
                      autofocus: peers.length == 1,
                      minVerticalPadding: 16,
                      leading: Icon(lanDeviceIcon(peer.kind)),
                      title: Text(
                        peer.name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(
                        _subtitle(link, peer),
                      ),
                      trailing: PopupMenuButton<String>(
                        tooltip: '裝置操作',
                        enabled: !_busy && !link.connecting,
                        onSelected: (_) => _forget(peer),
                        itemBuilder: (_) => const [
                          PopupMenuItem(value: 'forget', child: Text('忘記配對')),
                        ],
                      ),
                      onTap: _busy || link.connecting
                          ? null
                          : () => _connect(peer),
                    ),
                  ),
                if (_error ?? link.error case final message?)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(
                      message,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (link.discoveryMessage.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text(link.discoveryMessage),
                  ),
                if (link.catalogPeerIds.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: FilledButton.tonalIcon(
                      onPressed: _busy || link.connecting
                          ? null
                          : () async {
                              setState(() => _busy = true);
                              try {
                                await link.refreshPeerCatalogs();
                              } finally {
                                if (mounted) setState(() => _busy = false);
                              }
                            },
                      icon: const Icon(Icons.list_alt_rounded),
                      label: const Text('預譓所選裝置目錄'),
                    ),
                  ),

                TextButton.icon(
                  onPressed: () => setState(() => _manual = !_manual),
                  icon: const Icon(Icons.keyboard_rounded),
                  label: const Text('輸入位址連線'),
                ),
                if (_manual) ...[
                  TextField(
                    controller: _address,
                    autocorrect: false,
                    enableSuggestions: false,
                    decoration: const InputDecoration(
                      labelText: '對方顯示的本機位址',
                      hintText: '192.168.1.8:53120',
                    ),
                    onSubmitted: (_) => _connect(null),
                  ),
                  const SizedBox(height: 12),
                  FilledButton(
                    onPressed: _busy ? null : () => _connect(null),
                    child: const Text('連線'),
                  ),
                ],
                const SizedBox(height: 24),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
