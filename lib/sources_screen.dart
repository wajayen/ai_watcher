import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_shutdown.dart';
import 'app_routes.dart';
import 'core_bridge.dart';
import 'local_store.dart';
import 'models.dart';
import 'source_status.dart';
import 'widgets.dart';

String sourceTimestamp(DateTime? value) {
  if (value == null) return '尚無記錄';
  final local = value.toLocal();
  String two(int number) => number.toString().padLeft(2, '0');
  return '${local.month}/${local.day} ${two(local.hour)}:${two(local.minute)}';
}

class SourcesScreen extends StatefulWidget {
  const SourcesScreen({
    super.key,
    required this.repository,
    required this.store,
    this.allowSwitch = false,
    this.initialSource,
    this.drama,
  });

  final AppRepository repository;
  final LocalStore store;
  final bool allowSwitch;
  final String? initialSource;
  final Drama? drama;

  @override
  State<SourcesScreen> createState() => _SourcesScreenState();
}

class _SourcesScreenState extends State<SourcesScreen> with RouteAware {
  final _statuses = <String, SourceStatus>{};
  final _errors = <String, String>{};
  final _pending = <String>{};
  final _revisions = <String, int>{};
  final _expandedHealth = <String>{};
  ModalRoute<dynamic>? _route;
  bool _visible = true;
  Timer? _timer;
  bool _polling = false;
  int _ticks = 0;
  DateTime? _retriedAt;
  late final int _profileEpoch;
  void _retryVideo() {
    if (!mounted ||
        !_visible ||
        widget.store.locked ||
        _profileEpoch != widget.store.profileEpoch ||
        !widget.repository.supportsSourceManagement ||
        WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
      return;
    }
    const id = 'huangguo-video';
    final status = _statuses[id];
    if (status == null ||
        !status.needsVideoRetry ||
        status.retryAt == _retriedAt ||
        _pending.contains(id)) {
      return;
    }
    final site = widget.store.visibleSources
        .where((s) => s.id == id)
        .firstOrNull;
    if (site == null) return;
    _retriedAt = status.retryAt;
    unawaited(_run(site, 'recheck'));
  }

  @override
  void initState() {
    super.initState();
    _profileEpoch = widget.store.profileEpoch;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ShutdownCoordinator.current.suppressCurtain(true, owner: this);
    });
    unawaited(_refresh());
    _startPolling();
  }

  void _startPolling() {
    if (_timer != null || !_visible) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!_visible) return;
      _ticks++;
      _retryVideo();
      if (_statuses.values.any((status) => status.retryAt != null)) {
        setState(() {});
      }
      if (_ticks % 2 == 0) {
        if (_statuses.values.any((status) => status.running)) {
          unawaited(_refresh(busyOnly: true));
        } else if (_ticks % 10 == 0) {
          unawaited(_refresh());
        }
      }
    });
  }

  void _setVisible(bool visible) {
    if (_visible == visible) return;
    _visible = visible;
    if (!visible) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _startPolling();
    unawaited(_refresh());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (_route != route) {
      appRouteObserver.unsubscribe(this);
      _route = route;
      if (route != null) appRouteObserver.subscribe(this, route);
    }
    _setVisible(route?.isCurrent ?? true);
  }

  @override
  void didPushNext() => _setVisible(false);

  @override
  void didPopNext() => _setVisible(true);

  @override
  void didPop() => _setVisible(false);

  @override
  void dispose() {
    appRouteObserver.unsubscribe(this);
    _timer?.cancel();
    ShutdownCoordinator.current.suppressCurtain(false, owner: this);
    super.dispose();
  }

  static const _sourceStatusTimeout = Duration(seconds: 25);

  Future<void> _refresh({bool busyOnly = false}) async {
    if (_polling) return;
    _polling = true;
    final epoch = widget.store.profileEpoch;
    final targets = widget.store.sources
        .where(
          (source) =>
              !busyOnly ||
              _statuses[source.id]?.running == true ||
              _pending.contains(source.id),
        )
        .toList();
    try {
      await Future.wait([
        for (final source in targets)
          (() async {
            final revision = _revisions[source.id] ?? 0;
            try {
              final status = await widget.repository
                  .sourceStatus(source.id)
                  .timeout(_sourceStatusTimeout);
              if (!mounted ||
                  epoch != widget.store.profileEpoch ||
                  revision != (_revisions[source.id] ?? 0)) {
                return;
              }
              setState(() {
                _statuses[source.id] = status;
                _errors.remove(source.id);
              });
            } catch (error) {
              if (mounted &&
                  epoch == widget.store.profileEpoch &&
                  revision == (_revisions[source.id] ?? 0)) {
                setState(() => _errors[source.id] = error.toString());
              }
            }
          })(),
      ]);
    } finally {
      _polling = false;
    }
  }

  Future<void> _run(SourceSite source, String operation) async {
    if (_pending.contains(source.id)) return;
    final epoch = widget.store.profileEpoch;
    setState(() {
      _pending.add(source.id);
      _errors.remove(source.id);
      _revisions[source.id] = (_revisions[source.id] ?? 0) + 1;
      if (operation == 'check' || operation == 'checkCatalog') {
        _expandedHealth.add(source.id);
      }
    });
    try {
      final status = operation == 'cancel'
          ? await widget.repository.cancelSourceJob(source.id)
          : await widget.repository.startSourceJob(
              source.id,
              operation,
              drama: source.id == widget.drama?.source ? widget.drama : null,
            );
      if (mounted && epoch == widget.store.profileEpoch) {
        setState(() => _statuses[source.id] = status);
      }
    } catch (error) {
      if (mounted && epoch == widget.store.profileEpoch) {
        setState(() => _errors[source.id] = error.toString());
      }
    } finally {
      if (mounted) setState(() => _pending.remove(source.id));
    }
  }

  Future<void> _copy(SourceSite source, SourceStatus status) async {
    final text = StringBuffer('${source.name}\n');
    text.writeln(
      '快取 ${status.count} 部，更新 ${sourceTimestamp(status.updatedAt)}',
    );
    final health = status.health;
    if (health != null) {
      text.writeln('${health.label} · ${sourceTimestamp(health.checkedAt)}');
      if (health.sample.isNotEmpty) text.writeln('檢測劇集：${health.sample}');
      text.writeln(health.stageSummary);
      for (final step in health.steps) {
        text.writeln('${step.name}：${step.message}');
        text.writeln(
          '${step.host} HTTP ${step.httpStatus} · ${step.elapsedMs} ms',
        );
        if (step.cfRay.isNotEmpty) text.writeln('CF Ray: ${step.cfRay}');
      }
    }
    if (status.routeSummary.isNotEmpty) text.writeln(status.routeSummary);
    if (status.error.isNotEmpty) text.writeln(status.error);
    if (status.storageError.isNotEmpty) text.writeln(status.storageError);
    await Clipboard.setData(ClipboardData(text: text.toString()));
    if (mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('診斷資訊已複製')));
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (context, _) {
      final sources = widget.store.sources.toList();
      final rank = {for (final entry in sources.indexed) entry.$2.id: entry.$1};
      sources.sort((a, b) {
        final aFirst = a.id == widget.initialSource ? 0 : 1;
        final bFirst = b.id == widget.initialSource ? 0 : 1;
        if (aFirst != bFirst) return aFirst.compareTo(bFirst);
        return rank[a.id]!.compareTo(rank[b.id]!);
      });
      return Scaffold(
        appBar: AppBar(title: const Text('站源管理')),
        body: ScrollConfiguration(
          behavior: ScrollConfiguration.of(context).copyWith(overscroll: false),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  padding: const EdgeInsets.all(16),
                  children: [
                    const Padding(
                      padding: EdgeInsets.only(bottom: 16),
                      child: Text('勾選要顯示在瀏覽介面的站源。各站源也可分別更新與檢測；離開此頁後更新工作仍會繼續。'),
                    ),
                    if (sources.isEmpty)
                      const Padding(
                        padding: EdgeInsets.all(24),
                        child: Text('目前使用者沒有可用站源'),
                      ),
                    for (final group in SourceGroup.fromSources(sources))
                      if (group.sources.length > 1)
                        Card(
                          clipBehavior: Clip.antiAlias,
                          child: ExpansionTile(
                            key: PageStorageKey('source-group-${group.id}'),
                            initiallyExpanded: group.sources.any(
                              (source) => source.id == widget.initialSource,
                            ),
                            leading: const Icon(Icons.hub_outlined),
                            title: Text(group.name),
                            subtitle: Text(
                              '${group.sources.length} 個入口 · ${group.sources.fold<int>(0, (count, source) => count + (_statuses[source.id]?.count ?? 0))} 部',
                            ),
                            childrenPadding: const EdgeInsets.all(8),
                            children: [
                              for (final source in group.sources)
                                _sourceCard(source),
                            ],
                          ),
                        )
                      else
                        for (final source in group.sources) _sourceCard(source),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
  );

  Widget _sourceCard(SourceSite source) {
    final status = _statuses[source.id];
    final pending = _pending.contains(source.id);
    final busy = pending || status?.running == true;
    final seconds = status?.retrySeconds ?? 0;
    final actionsEnabled =
        !busy && seconds == 0 && widget.repository.supportsSourceManagement;
    final menuEnabled =
        seconds == 0 && widget.repository.supportsSourceManagement;
    final error = _errors[source.id] ?? status?.error ?? '';
    final health = status?.health;
    final healthExpanded = _expandedHealth.contains(source.id);
    final capabilities = widget.repository.sourceCapabilities(source.id);
    final colors = Theme.of(context).colorScheme;
    return Card(
      key: ValueKey('source-${source.id}'),
      margin: const EdgeInsets.only(bottom: 16),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.dns_outlined),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    source.name,
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                Text('${status?.count ?? 0} 部'),
              ],
            ),
            CheckboxListTile(
              key: ValueKey('source-visible-${source.id}'),
              contentPadding: EdgeInsets.zero,
              title: const Text('顯示此站源'),
              subtitle: source.catalogPausedReason.isEmpty
                  ? null
                  : Text(source.catalogPausedReason),
              value: widget.store.isSourceVisible(source.id),
              onChanged: (value) => value == null
                  ? null
                  : saveUserChange(
                      context,
                      () => widget.store.setSourceVisible(source.id, value),
                    ),
            ),
            const SizedBox(height: 8),
            Text('最近更新：${sourceTimestamp(status?.updatedAt)}'),
            Text(
              '功能宣告：${[if (capabilities.categories) '分類', if (capabilities.search.online) '線上搜尋', if (capabilities.search.paged) '搜尋分頁', if (capabilities.downloads) '下載', if (capabilities.casting) '投放'].join(' · ')}（可用狀態請見檢測結果）',
            ),
            if (status != null && status.count > 0)
              Text(
                '已載入至第 ${status.page} 頁${status.hasMore ? ' · 可繼續載入' : ' · 目前分頁已載入完'}',
              ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.icon(
                  key: ValueKey('update-${source.id}'),
                  onPressed: actionsEnabled
                      ? () => _run(source, 'update')
                      : null,
                  icon: const Icon(Icons.sync_rounded),
                  label: const Text('更新'),
                ),
                OutlinedButton.icon(
                  key: ValueKey('check-${source.id}'),
                  onPressed: actionsEnabled
                      ? () => _run(source, 'check')
                      : null,
                  icon: const Icon(Icons.network_check),
                  label: const Text('檢測目錄、搜尋與播放'),
                ),
                if (status?.running == true)
                  TextButton(
                    onPressed: pending ? null : () => _run(source, 'cancel'),
                    child: const Text('停止'),
                  ),
                PopupMenuButton<String>(
                  tooltip: '${source.name}更多操作',
                  enabled: menuEnabled,
                  onSelected: (operation) => _run(source, operation),
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'more',
                      enabled: status?.hasMore ?? true,
                      child: const Text('繼續載入一頁'),
                    ),
                    const PopupMenuItem(value: 'metadata', child: Text('補齊資料')),
                    if (source.id == 'huangdou')
                      PopupMenuItem(
                        value: 'vipMetadata',
                        enabled: (status?.unknownVip ?? 0) > 0,
                        child: Text('補齊 VIP 資料（${status?.unknownVip ?? 0} 部）'),
                      ),
                    const PopupMenuItem(
                      value: 'checkCatalog',
                      child: Text('檢測目錄與搜尋'),
                    ),
                  ],
                ),
              ],
            ),
            if (busy) ...[
              const SizedBox(height: 12),
              LinearProgressIndicator(
                value: status != null && status.total > 0
                    ? (status.completed / status.total).clamp(0, 1)
                    : null,
              ),
              const SizedBox(height: 8),
              Text(
                '${status?.stage ?? '准备中'}${(status?.total ?? 0) > 0 ? ' · ${status!.completed}/${status.total}' : ''}',
              ),
            ] else if (status != null && status.stage.isNotEmpty) ...[
              const SizedBox(height: 12),
              Text(
                '${status.stage}${status.added > 0 ? ' · 新增 ${status.added} 部' : ''}',
              ),
            ],
            if (seconds > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  '請在 $seconds 秒後重試',
                  style: TextStyle(color: colors.error),
                ),
              ),
            if (source.id == 'huangguo-video' && status?.retryAt != null) ...[
              if (seconds > 0 &&
                  status!.operation != 'recheck' &&
                  widget.store.isSourceVisible(source.id))
                const Text('保持此頁開啟，倒數結束後將自動重測一次。'),
              if (widget.allowSwitch)
                Wrap(
                  children: [
                    for (final alternative in widget.store.visibleSources)
                      if ({'huangguoai', 'cloudfront'}.contains(alternative.id))
                        TextButton(
                          onPressed: () => Navigator.pop(context, alternative),
                          child: Text('切換至${alternative.name}'),
                        ),
                  ],
                ),
            ],
            if (error.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SelectableText(
                      error,
                      style: TextStyle(color: colors.error),
                    ),
                    if (!busy &&
                        seconds == 0 &&
                        widget.repository.supportsSourceManagement)
                      TextButton.icon(
                        key: ValueKey('retry-update-${source.id}'),
                        onPressed: () => _run(source, 'update'),
                        icon: const Icon(Icons.refresh_rounded),
                        label: Text('重試 ${source.name} 更新'),
                      ),
                  ],
                ),
              ),
            if (status != null && status.storageError.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      status.storageError,
                      style: TextStyle(color: colors.error),
                    ),
                    TextButton.icon(
                      key: ValueKey('save-${source.id}'),
                      onPressed:
                          !busy && widget.repository.supportsSourceManagement
                          ? () => _run(source, 'retrySave')
                          : null,
                      icon: const Icon(Icons.save_outlined),
                      label: const Text('重試儲存'),
                    ),
                  ],
                ),
              ),
            if (health != null) ...[
              const Divider(height: 28),
              Row(
                children: [
                  Expanded(
                    child: Semantics(
                      expanded: healthExpanded,
                      child: Tooltip(
                        message: healthExpanded ? '收合檢測詳情' : '展開檢測詳情',
                        child: TextButton(
                          key: ValueKey('health-toggle-${source.id}'),
                          onPressed: () => setState(() {
                            if (healthExpanded) {
                              _expandedHealth.remove(source.id);
                            } else {
                              _expandedHealth.add(source.id);
                            }
                          }),
                          style: TextButton.styleFrom(
                            foregroundColor: colors.onSurface,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 8,
                            ),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(health.label),
                                    Text(
                                      health.stageSummary,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                    if (status?.routeSummary.isNotEmpty ??
                                        false)
                                      Text(
                                        status!.routeSummary,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    if (source.id == 'huangguo-video' &&
                                        health.steps.any(
                                          (step) =>
                                              step.id == 'detail' &&
                                              step.httpStatus == 403,
                                        ))
                                      Text(
                                        '站方拒絕詳情請求，請稍後重試或切換到黃果 AI、黃果舊版。',
                                        style: TextStyle(color: colors.error),
                                      ),
                                    Text(
                                      sourceTimestamp(health.checkedAt),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                healthExpanded
                                    ? Icons.expand_less_rounded
                                    : Icons.expand_more_rounded,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: '複製診斷資訊',
                    onPressed: () => _copy(source, status!),
                    icon: const Icon(Icons.copy_rounded),
                  ),
                ],
              ),
              if (healthExpanded) ...[
                if (health.sample.isNotEmpty) Text('檢測劇集：${health.sample}'),
                for (final step in health.steps)
                  Padding(
                    padding: const EdgeInsets.only(top: 10),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          switch (step.state) {
                            'ok' => Icons.check_circle_outline,
                            'failed' => Icons.error_outline,
                            'warning' => Icons.warning_amber_rounded,
                            _ => Icons.info_outline,
                          },
                          size: 20,
                          color: switch (step.state) {
                            'ok' => colors.primary,
                            'failed' => colors.error,
                            'warning' => Colors.amber.shade800,
                            _ => colors.onSurfaceVariant,
                          },
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${step.name}：${step.message}'),
                              if (step.host.isNotEmpty || step.httpStatus > 0)
                                Text(
                                  '${step.host}${step.httpStatus > 0 ? ' · HTTP ${step.httpStatus}' : ''} · ${step.elapsedMs} ms',
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ] else ...[
              const SizedBox(height: 12),
              const Text('尚未檢測連線'),
            ],
          ],
        ),
      ),
    );
  }
}

class SourceDiagnosticsButton extends StatelessWidget {
  const SourceDiagnosticsButton({
    super.key,
    required this.repository,
    required this.store,
    required this.drama,
  });
  final AppRepository repository;
  final LocalStore store;
  final Drama drama;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    onPressed: () => Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => SourcesScreen(
          repository: repository,
          store: store,
          initialSource: drama.source,
          drama: drama,
        ),
      ),
    ),
    icon: const Icon(Icons.network_check),
    label: const Text('站源诊断'),
  );
}
