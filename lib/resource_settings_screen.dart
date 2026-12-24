import 'dart:io';
import 'package:flutter/material.dart';

import 'core_bridge.dart';
import 'download_preferences.dart';
import 'local_store.dart';
import 'resource_settings.dart';
import 'widgets.dart';

class DownloadPreferencesScreen extends StatelessWidget {
  const DownloadPreferencesScreen({super.key, required this.store});
  final LocalStore store;
  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: store,
    builder: (context, _) {
      final preferences = store.downloadPreferences;
      return Scaffold(
        appBar: AppBar(title: const Text('下載偏好')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                ListTile(
                  title: const Text('預設畫質'),
                  subtitle: const Text('指定畫質無法使用時，改用來源站提供的可用版本。'),
                ),
                DropdownButtonFormField<int>(
                  initialValue: preferences.quality,
                  decoration: const InputDecoration(labelText: '下載畫質'),
                  items: [
                    for (final value in DownloadPreferences.qualities)
                      DropdownMenuItem(
                        value: value,
                        child: Text(value == 0 ? '自動 · 優先高畫質' : '${value}P'),
                      ),
                  ],
                  onChanged: !store.canDownload
                      ? null
                      : (value) {
                          if (value != null) {
                            saveUserChange(
                              context,
                              () => store.setDownloadPreferences(
                                preferences.copyWith(quality: value),
                              ),
                            );
                          }
                        },
                ),
                const SizedBox(height: 12),
                SwitchListTile(
                  value: preferences.includeVip,
                  title: const Text('預設包含 VIP 集'),
                  subtitle: const Text('VIP 集可能僅提供試看內容；下載前仍可調整選擇。'),
                  onChanged: !store.canDownload
                      ? null
                      : (value) => saveUserChange(
                          context,
                          () => store.setDownloadPreferences(
                            preferences.copyWith(includeVip: value),
                          ),
                        ),
                ),
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('偏好會儲存在目前使用者的設定中，並套用於下載選集、批次下載與更新本劇。'),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class ResourceSettingsScreen extends StatefulWidget {
  const ResourceSettingsScreen({
    super.key,
    required this.repository,
    required this.store,
  });
  final AppRepository repository;
  final LocalStore store;
  @override
  State<ResourceSettingsScreen> createState() => _ResourceSettingsScreenState();
}

class _ResourceSettingsScreenState extends State<ResourceSettingsScreen> {
  final _proxy = TextEditingController();
  final _hongguoCookie = TextEditingController();
  final _signerUrl = TextEditingController();
  final _signerToken = TextEditingController();
  final _asrUrl = TextEditingController();
  final _asrKey = TextEditingController();
  final _asrModel = TextEditingController();
  late final int _epoch = widget.store.profileEpoch;
  ResourceSettings? _settings;
  String _mode = 'auto';
  int _catalog = 3, _interval = 250, _downloads = 2;
  int _minFree = 256;
  bool _unmetered = false, _charging = false;
  bool _folders = false,
      _hongguoFallback = true,
      _busy = false,
      _showProxy = false,
      _showHongguoCookie = false,
      _showSignerToken = false,
      _showAsrKey = false;
  String? _error;
  bool get _allowed =>
      widget.store.profileEpoch == _epoch &&
      !widget.store.locked &&
      widget.store.profile.admin;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _proxy.dispose();
    _hongguoCookie.dispose();
    _signerUrl.dispose();
    _signerToken.dispose();
    _asrUrl.dispose();
    _asrKey.dispose();
    _asrModel.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final settings = await widget.repository.resourceSettings();
      if (!mounted || !_allowed) return;
      setState(() {
        _settings = settings;
        _mode = settings.proxyMode;
        _proxy.text = settings.proxyUrl;
        _hongguoCookie.text = settings.hongguoCookie;
        _signerUrl.text = settings.openhgSignerUrl;
        _signerToken.text = settings.openhgSignerToken;
        _asrUrl.text = settings.asrApiUrl;
        _asrKey.text = settings.asrApiKey;
        _asrModel.text = settings.asrModel;
        _catalog = settings.catalogConcurrency;
        _interval = settings.catalogIntervalMs;
        _downloads = settings.downloadConcurrency;
        _folders = settings.downloadBySource;
        _minFree = settings.downloadMinFreeMiB;
        _unmetered = settings.downloadOnlyUnmetered;
        _charging = settings.downloadOnlyCharging;
        _hongguoFallback = settings.allowHongguoFallback;
        _error = null;
      });
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    }
  }

  Future<void> _save() async {
    if (_busy || !_allowed) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final settings = await widget.repository.saveResourceSettings(
        ResourceSettings(
          proxyMode: _mode,
          proxyUrl: _proxy.text.trim(),
          hongguoCookie: _hongguoCookie.text.trim(),
          openhgSignerUrl: _signerUrl.text.trim(),
          openhgSignerToken: _signerToken.text.trim(),
          asrApiUrl: _asrUrl.text.trim(),
          asrApiKey: _asrKey.text.trim(),
          asrModel: _asrModel.text.trim(),
          catalogConcurrency: _catalog,
          catalogIntervalMs: _interval,
          downloadConcurrency: _downloads,
          downloadBySource: _folders,
          downloadOnlyUnmetered: _unmetered,
          downloadOnlyCharging: _charging,
          downloadMinFreeMiB: _minFree,
          allowHongguoFallback: _hongguoFallback,
        ),
      );
      if (!mounted || !_allowed) return;
      setState(() => _settings = settings);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('設定已儲存，將套用於後續請求與下載工作')));
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _count(String title, int value, ValueChanged<int> change) =>
      DropdownButtonFormField<int>(
        initialValue: value,
        decoration: InputDecoration(labelText: title),
        items: [
          for (var i = 1; i <= 6; i++)
            DropdownMenuItem(value: i, child: Text('$i')),
        ],
        onChanged: _busy
            ? null
            : (value) {
                if (value != null) setState(() => change(value));
              },
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('網路與資源'),
      actions: [
        TextButton(
          onPressed: _busy || _settings == null || !_allowed ? null : _save,
          child: const Text('儲存'),
        ),
      ],
    ),
    body: !_allowed
        ? const StatusPanel(title: '需要管理員權限', message: '請返回後切換為管理員。')
        : _settings == null
        ? _error == null
              ? const Center(child: CircularProgressIndicator())
              : StatusPanel(title: '無法讀取設定', message: _error!, onRetry: _load)
        : Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_busy) const LinearProgressIndicator(),
                  if (_settings!.warning.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(_settings!.warning),
                    ),
                  DropdownButtonFormField<String>(
                    initialValue: _mode,
                    decoration: const InputDecoration(labelText: '連線方式'),
                    items: const [
                      DropdownMenuItem(value: 'auto', child: Text('自動')),
                      DropdownMenuItem(value: 'direct', child: Text('直接連線')),
                      DropdownMenuItem(value: 'manual', child: Text('手動代理')),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _mode = value ?? 'auto'),
                  ),
                  if (_mode == 'auto')
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _settings!.systemProxyStatus.isEmpty
                            ? '使用系統靜態代理；未設定時使用環境變數或直接連線。'
                            : _settings!.systemProxyStatus,
                      ),
                    ),
                  if (_mode == 'manual')
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: TextField(
                        controller: _proxy,
                        obscureText: !_showProxy,
                        enableSuggestions: false,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: '代理位址',
                          hintText: 'http://127.0.0.1:7890',
                          helperText: '支援 HTTP、HTTPS、SOCKS5；僅儲存在本機，不會加入設定備份。',
                          helperMaxLines: 3,
                          suffixIcon: IconButton(
                            tooltip: _showProxy ? '隱藏代理位址' : '顯示代理位址',
                            onPressed: () =>
                                setState(() => _showProxy = !_showProxy),
                            icon: Icon(
                              _showProxy
                                  ? Icons.visibility_off_outlined
                                  : Icons.visibility_outlined,
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(height: 28),
                                    const SizedBox(height: 20),
                  TextField(
                    controller: _signerUrl,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: '紅果簽名服務位址',
                      hintText: 'https://signer.example.com',
                      helperText: '填openhongguo-signer 服務位址時，帶簽名的請求改由該服務簽章，可避開本機簽名演算法失效；留空則用 SDK 內建簽名。',
                      helperMaxLines: 3,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _signerToken,
                    obscureText: !_showSignerToken,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: '紅果簽名服務 Token',
                      hintText: '服務端設定 SIGNER_TOKEN 時才需要',
                      suffixIcon: IconButton(
                        tooltip: _showSignerToken ? '隱藏 Token' : '顯示 Token',
                        onPressed: () => setState(() => _showSignerToken = !_showSignerToken),
                        icon: Icon(_showSignerToken ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  TextField(
                    controller: _hongguoCookie,
                    obscureText: !_showHongguoCookie,
                    enableSuggestions: false,
                    autocorrect: false,
                    decoration: InputDecoration(
                      labelText: '紅果登入 Cookie',
                      hintText: 'passport_csrf_token=...; sessionid=...; odin_tt=...',
                      helperText: '貼上紅果登入後複製的 Cookie，取流與搜尋改走登入態接口，可避開匿名裝置限流與 444 風控；僅儲存在本機，不會加入設定備份。',
                      helperMaxLines: 3,
                      suffixIcon: IconButton(
                        tooltip: _showHongguoCookie ? '隱藏紅果 Cookie' : '顯示紅果 Cookie',
                        onPressed: () =>
                            setState(() => _showHongguoCookie = !_showHongguoCookie),
                        icon: Icon(
                          _showHongguoCookie
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                                      ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _asrUrl,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'AI 音軌辨識服務位址',
                        hintText: 'https://api.openai.com/v1/audio/transcriptions',
                        helperText: '字幕線上搜尋為空時，改用本機音軌檔案往該介面轉字並生成 SRT；需填下方 API 金鑰。',
                        helperMaxLines: 3,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _asrKey,
                      obscureText: !_showAsrKey,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'AI 音軌辨識 API 金鑰',
                        hintText: 'sk-...',
                        suffixIcon: IconButton(
                          tooltip: _showAsrKey ? '隱藏 API 金鑰' : '顯示 API 金鑰',
                          onPressed: () => setState(() => _showAsrKey = !_showAsrKey),
                          icon: Icon(_showAsrKey ? Icons.visibility_off_outlined : Icons.visibility_outlined),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: _asrModel,
                      enableSuggestions: false,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: 'AI 音軌辨識模型',
                        hintText: 'whisper-1',
                        helperText: '留空或改用預設模型時不影響字幕產生。',
                      ),
                    ),
                    _count('目錄請求並行數', _catalog, (value) => _catalog = value),
                  const SizedBox(height: 16),
                  Text('目錄請求間隔 · $_interval 毫秒'),
                  Slider(
                    value: _interval.toDouble(),
                    min: 0,
                    max: 5000,
                    divisions: 100,
                    label: '$_interval 毫秒',
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _interval = value.round()),
                  ),
                  const SizedBox(height: 16),
                  _count('同時下載數量', _downloads, (value) => _downloads = value),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _unmetered,
                    title: const Text('僅使用非計量網路下載'),
                    subtitle: Text(
                      Platform.isAndroid
                          ? '使用行動或其他計量連線時等待，條件恢復後繼續。'
                          : '此平台無法判斷連線費率，可關閉已儲存的限制。',
                    ),
                    onChanged: _busy || (!Platform.isAndroid && !_unmetered)
                        ? null
                        : (value) => setState(() => _unmetered = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _charging,
                    title: const Text('僅在接上電源時下載'),
                    subtitle: const Text('Android 與 Windows 支援；讀不到電源狀態時等待。'),
                    onChanged:
                        _busy ||
                            (!Platform.isAndroid &&
                                !Platform.isWindows &&
                                !_charging)
                        ? null
                        : (value) => setState(() => _charging = value),
                  ),
                  DropdownButtonFormField<int>(
                    initialValue: _minFree,
                    decoration: const InputDecoration(labelText: '下載保留空間'),
                    items: [
                      for (final value in {
                        ...[0, 256, 512, 1024, 2048, 4096],
                        _minFree,
                      }.toList()..sort())
                        DropdownMenuItem(
                          value: value,
                          child: Text(value == 0 ? '不預留空間' : '$value MiB'),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (value) {
                            if (value != null) setState(() => _minFree = value);
                          },
                  ),

                  const SizedBox(height: 12),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _folders,
                    title: const Text('依站源分類儲存'),
                    subtitle: const Text('新工作會放入各站源的子目錄，既有下載會繼續使用原位置。'),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _folders = value),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _hongguoFallback,
                    title: const Text('允許紅果第三方備援取流'),
                    subtitle: const Text(
                      '主要取流方式都失敗時，才會向 djapi.999888456.xyz 傳送劇集與影片 ID；關閉後不會呼叫此服務。',
                    ),
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _hongguoFallback = value),
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
  );
}
