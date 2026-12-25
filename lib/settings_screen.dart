import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'core_bridge.dart';
import 'app_theme.dart';
import 'background_downloads.dart';
import 'local_store.dart';
import 'local_backup_codec.dart';
import 'profiles_screen.dart';
import 'app_build.dart';
import 'sources_screen.dart';
import 'widgets.dart';
import 'resource_settings_screen.dart';
import 'lan_screen.dart';
import 'app_diagnostics.dart';
import 'background_work_monitor.dart';
import 'background_work_tile.dart';
import 'download_storage.dart';

String storageSize(int bytes) {
  if (bytes < 0) return '暫不可用';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  if (bytes < 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
}

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;
  String? _message;

  Future<void> _chooseTheme() async {
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('外觀主題'),
        children: [
          RadioGroup<String>(
            groupValue: widget.store.themeMode,
            onChanged: (value) => Navigator.pop(context, value),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final mode in ['light', 'dark', 'system'])
                  RadioListTile<String>(
                    value: mode,
                    title: Text(AppTheme.label(mode)),
                    subtitle: mode == 'system'
                        ? const Text('依照裝置的深色模式自動切換')
                        : null,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (selected != null && mounted) {
      await saveUserChange(context, () => widget.store.setThemeMode(selected));
    }
  }

  Future<void> _exportDiagnostics() async {
    final epoch = widget.store.profileEpoch;
    if (!widget.store.profile.admin || widget.store.locked) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      Map<String, dynamic> native;
      try {
        native = await widget.repository.diagnostics();
      } catch (error) {
        native = {'unavailable': AppDiagnostics.sanitize(error)};
      }
      final background = await BackgroundWorkMonitor.read();
      final backgroundTasks = await BackgroundWorkMonitor.readAll();
      if (!mounted ||
          widget.store.profileEpoch != epoch ||
          !widget.store.profile.admin ||
          widget.store.locked) {
        return;
      }
      final content = const JsonEncoder.withIndent('  ').convert({
        ...AppDiagnostics.report(native),
        'backgroundWork': background.toJson(),
        'backgroundTasks': backgroundTasks
            .map((task) => task.toJson())
            .toList(),
      });
      final saved = await FilePicker.saveFile(
        fileName:
            '$appSlug-diagnostics-${DateTime.now().millisecondsSinceEpoch}.json',
        bytes: Uint8List.fromList(utf8.encode(content)),
        mimeType: 'application/json',
      );
      if (saved != null && mounted) setState(() => _message = '診斷報告已儲存');
    } catch (error) {
      if (mounted) setState(() => _message = AppDiagnostics.sanitize(error));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _backup(bool restore) async {
    setState(() {
      _busy = true;
      _message = null;
    });
    try {
      if (!restore) {
        final content = await widget.store.exportBackup();
        final saved = await FilePicker.saveFile(
          fileName:
              '$appSlug-backup-${DateTime.now().toIso8601String().substring(0, 10)}.json',
          bytes: Uint8List.fromList(utf8.encode(content)),
          mimeType: 'application/json',
        );
        if (saved != null && mounted) setState(() => _message = '備份已儲存');
      } else {
        final epoch = widget.store.profileEpoch;
        bool isCurrent() => mounted && widget.store.profileEpoch == epoch;
        final file = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: ['json'],
        );
        if (file == null || !isCurrent()) return;
        final content = await LocalBackupCodec.read(
          file.readAsByteStream(),
          isCurrent: isCurrent,
        );
        if (content == null || !isCurrent()) return;
        final data = widget.store.validateBackup(content);
        if (!mounted) return;
        final accepted = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('還原備份？'),
            content: Text(
              '包含 ${(data['profiles'] as List).length} 位使用者。這會取代本機使用者、追劇、觀看記錄與偏好設定；已下載影片會保留。還原後請使用備份中的管理員密碼登入。',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('取消'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('還原'),
              ),
            ],
          ),
        );
        if (accepted != true || !isCurrent()) return;
        await widget.store.importBackup(content);
        if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } catch (error) {
      if (mounted) setState(() => _message = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: widget.store,
    builder: (_, _) => Scaffold(
      appBar: AppBar(title: const Text('設定與備份')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.store.saveFailure != null)
                ListTile(
                  leading: const Icon(Icons.save_outlined),
                  title: const Text('本機資料尚未保存'),
                  subtitle: Text(widget.store.saveFailure!),
                  trailing: TextButton(
                    onPressed: () async {
                      try {
                        await widget.store.retrySave();
                      } catch (error) {
                        if (mounted) {
                          setState(() => _message = error.toString());
                        }
                      }
                    },
                    child: const Text('重試保存'),
                  ),
                ),
              ListTile(
                key: const ValueKey('lan-settings'),
                leading: const Icon(Icons.devices_rounded),
                title: const Text('裝置互聯'),
                subtitle: const Text('區域網路自動同步追劇與推送播放'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => openLanSync(context),
              ),
              if (widget.repository.supportsSourceManagement)
                ListTile(
                  leading: const Icon(Icons.dns_outlined),
                  title: const Text('站源管理'),
                  subtitle: const Text('勾選顯示站源，並管理更新與播放檢測'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => SourcesScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
              ListTile(
                key: const ValueKey('theme-setting'),
                leading: const Icon(Icons.palette_outlined),
                title: const Text('外觀主題'),
                subtitle: Text(AppTheme.label(widget.store.themeMode)),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: _chooseTheme,
              ),
              ListTile(
                leading: const Icon(Icons.people_outline),
                title: const Text('使用者管理'),
                subtitle: Text('目前：${widget.store.profile.name}'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => ProfilesScreen(store: widget.store),
                  ),
                ),
              ),
              if (widget.store.canDownload)
                ListTile(
                  leading: const Icon(Icons.download_outlined),
                  title: const Text('下載偏好'),
                  subtitle: Text(widget.store.downloadPreferences.qualityLabel),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          DownloadPreferencesScreen(store: widget.store),
                    ),
                  ),
                ),
              if (widget.store.canDownload)
                ListTile(
                  leading: const Icon(Icons.folder_outlined),
                  title: const Text('下載目錄與空間'),
                  subtitle: const Text('查看儲存用量、移轉已下載檔案'),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => StorageScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
              if (widget.store.profile.admin) ...[
                if (Platform.isAndroid || Platform.isWindows)
                  BackgroundWorkTile(
                    allowed: () =>
                        widget.store.profile.admin && !widget.store.locked,
                  ),
                ListTile(
                  leading: const Icon(Icons.settings_ethernet_rounded),
                  title: const Text('網路與資源'),
                  subtitle: const Text('代理、目錄請求間隔、下載並行數與站源目錄'),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute<void>(
                      builder: (_) => ResourceSettingsScreen(
                        repository: widget.repository,
                        store: widget.store,
                      ),
                    ),
                  ),
                ),
                SwitchListTile(
                  value: widget.store.autoExport,
                  title: const Text('下載完成後自動匯出 Emby'),
                  subtitle: const Text(
                    '在下載目錄的 exports 中產生影片與海報 URL 中繼資料，可將該目錄加入 Emby 媒體庫。',
                  ),
                  onChanged: _busy
                      ? null
                      : (value) async {
                          try {
                            if (value) {
                              await BackgroundDownloads.ensureStarted();
                            }
                            await widget.store.setAutoExport(value);
                          } catch (error) {
                            if (mounted) {
                              setState(() => _message = error.toString());
                            }
                          }
                        },
                ),
                SwitchListTile(
                  value: widget.store.exportPosters,
                  title: const Text('同時匯出海報檔案'),
                  subtitle: const Text('預設只寫入海報 URL。來源站海報需要解密，或外部讀取失敗時可開啟。'),
                  onChanged: _busy
                      ? null
                      : (value) => saveUserChange(
                          context,
                          () => widget.store.setExportPosters(value),
                        ),
                ),
                ListTile(
                  leading: const Icon(Icons.bug_report_outlined),
                  title: const Text('匯出診斷報告'),
                  subtitle: const Text('版本、平台、近期播放器事件及已遮蔽憑證的日誌'),
                  onTap: _busy ? null : _exportDiagnostics,
                ),
                ListTile(
                  leading: const Icon(Icons.backup_outlined),
                  title: const Text('匯出設定備份'),
                  subtitle: const Text('包含本機使用者、追劇、記錄與設定，不含影片檔案'),
                  onTap: _busy ? null : () => _backup(false),
                ),
                ListTile(
                  leading: const Icon(Icons.restore),
                  title: const Text('還原設定備份'),
                  onTap: _busy ? null : () => _backup(true),
                ),
              ],
              if (Platform.isIOS)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('iOS 下載與媒體處理需要讓應用保持在前景；切換至背景時會暫停，回到前景後可繼續。'),
                ),
              if (_busy) const LinearProgressIndicator(),
              if (_message != null)
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: SelectableText(_message!),
                ),
            ],
          ),
        ),
      ),
    ),
  );
}

class StorageScreen extends StatefulWidget {
  const StorageScreen({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;
  @override
  State<StorageScreen> createState() => _StorageScreenState();
}

class _StorageScreenState extends State<StorageScreen> {
  Map<String, dynamic>? _info;
  String? _error;
  bool _busy = false;
  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    try {
      final info = await widget.repository.storage();
      if (mounted) {
        setState(() {
          _info = info;
          _error = null;
        });
      }
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<String?> _chooseDirectory() async {
    final support = await getApplicationSupportDirectory();
    final directories = <String, String>{
      '${support.path}/downloads': '應用程式內部儲存空間',
    };
    if (DownloadStorage.android) {
      final external = await getExternalStorageDirectories() ?? [];
      for (var i = 0; i < external.length; i++) {
        directories['${external[i].path}/downloads'] = i == 0
            ? '裝置共用儲存空間（應用程式目錄）'
            : 'SD 卡 ${i + 1}（應用程式目錄）';
      }
    } else if (Platform.isIOS) {
      directories['${(await getApplicationDocumentsDirectory()).path}/downloads'] =
          '檔案 App 可見目錄';
    }
    if (!mounted) return null;
    final selected = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('選擇下載位置'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, '@browse'),
            child: const Text('選擇自訂資料夾'),
          ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, '@manual'),
            child: const Text('輸入完整路徑'),
          ),
          for (final entry in directories.entries)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, entry.key),
              child: Text(entry.value),
            ),
        ],
      ),
    );
    if (selected == '@browse') return DownloadStorage.chooseDirectory();
    if (selected != '@manual' || !mounted) return selected;
    final input = TextEditingController(
      text: _info?['directory'] as String? ?? '',
    );
    try {
      return await showDialog<String>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('自訂下載目錄'),
          content: TextField(
            controller: input,
            autofocus: true,
            autocorrect: false,
            decoration: const InputDecoration(
              labelText: '完整資料夾路徑',
              helperText: '可輸入尚未建立的目錄；目標須為空資料夾。',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, input.text.trim()),
              child: const Text('使用此路徑'),
            ),
          ],
        ),
      );
    } finally {
      input.dispose();
    }
  }

  Future<void> _cleanup() async {
    if (_busy) return;
    final directory = (_info?['directory'] as String? ?? '').trim();
    if (directory.isEmpty) {
      setState(() => _error = '尚未設定下輇目錄');
      return;
    }
    final dir = Directory(directory);
    if (!await dir.exists()) {
      setState(() => _error = '下輇目錄不存在：$directory');
      return;
    }
    final files = <File>[];
    await for (final entity in dir.list(recursive: true)) {
      if (entity is File) files.add(entity);
    }
    if (files.isEmpty) {
      setState(() => _error = '下輇目錄沒有可清理的檔案');
      return;
    }
    var bytes = 0;
    for (final file in files) {
      bytes += await file.length();
    }
    if (!mounted) return;
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: const Text('一錮清理下輇快取？'),
        content: Text(
          '將刪除 $directory 底下的 ${files.length} 個檔案，選放 ${storageSize(bytes)}。下輇索引與本機劇庫紀錄保留，重新下輇即可取回。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('清理'),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    var failed = 0;
    for (final file in files) {
      try {
        await file.delete();
      } catch (_) {
        failed++;
      }
    }
    await _refresh();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            failed == 0
                ? '已清理 ${files.length} 個檔案，選放 ${storageSize(bytes)}'
                : '清理完成，$failed 個檔案刪除失林',
          ),
        ),
      );
    }
  }

  Future<void> _move() async {
    if (_busy || !widget.store.profile.admin) return;
    final epoch = widget.store.profileEpoch;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final target = await _chooseDirectory();
      if (target == null || !mounted) return;
      if (target.trim().isEmpty) throw AppFailure('請輸入完整的下載目錄路徑');
      final yes = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          scrollable: true,
          title: const Text('變更下載目錄並移轉內容？'),
          content: Text(
            '實際下載目錄：\n$target\n\n目標須為空資料夾。下載會先暫停，影片、合併成品及匯出內容會在核對成功後移轉；失敗時保留原目錄。Android 權限不足時會開啟系統讀寫授權。',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('移轉'),
            ),
          ],
        ),
      );
      if (yes != true || !mounted) return;
      if (widget.store.profileEpoch != epoch || !widget.store.profile.admin) {
        throw AppFailure('使用者已變更，請重新操作');
      }
      await widget.repository.moveDownloads(target);
      await _refresh();
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Scaffold(
      appBar: AppBar(title: const Text('下載目錄與空間')),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 720),
          child: ListView(
            padding: const EdgeInsets.all(20),
            children: [
              if (_info != null) ...[
                Text(
                  '已使用 ${storageSize((_info!['bytes'] as num?)?.toInt() ?? 0)}',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(
                  '剩餘 ${storageSize((_info!['free'] as num?)?.toInt() ?? -1)} · ${_info!['files'] ?? 0} 個檔案',
                ),
                const SizedBox(height: 24),
                const Text('目前下載目錄'),
                const SizedBox(height: 8),
                SelectableText(_info!['directory'] as String? ?? ''),
                TextButton.icon(
                  onPressed: () => Clipboard.setData(
                    ClipboardData(text: _info!['directory'] as String? ?? ''),
                  ),
                  icon: const Icon(Icons.copy),
                  label: const Text('複製路徑'),
                ),
                const SizedBox(height: 20),
                const Text('可在下載頁刪除不需要的分集，或在本機媒體頁刪除合併成品或 Emby 匯出內容，以釋出空間。'),
              ],
              if (_busy || (_info == null && _error == null))
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: LinearProgressIndicator(),
                ),
              if (_busy) const Text('正在處理下載目錄，請保持應用執行…'),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(_error!),
                ),
              if (widget.store.profile.admin)
                FilledButton.icon(
                  onPressed: _busy ? null : _cleanup,
                  icon: const Icon(Icons.cleaning_services_outlined),
                  label: const Text('一錮清理下輇快取'),
                ),
              if (widget.store.profile.admin)
                FilledButton.icon(
                  onPressed: _busy ? null : _move,
                  icon: const Icon(Icons.drive_file_move_outline),
                  label: const Text('變更並移轉目錄'),
                ),
              TextButton(
                onPressed: _busy ? null : _refresh,
                child: const Text('重新整理用量'),
              ),
            ],
          ),
        ),
      ),
    ),
  );
}
