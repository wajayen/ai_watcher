import 'dart:io';
import 'dart:convert';
import 'app_routes.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:window_manager/window_manager.dart';

import 'core_bridge.dart';
import 'source_registry_repair.dart';
import 'app_layout.dart';
import 'app_theme.dart';
import 'cast_controller.dart';
import 'home_screen.dart';
import 'local_store.dart';
import 'profiles_screen.dart';
import 'media_library.dart';
import 'package_smoke.dart';
import 'lan_controller.dart';
import 'player_screen.dart';
import 'native_worker.dart';
import 'app_diagnostics.dart';
import 'app_shutdown.dart';

Future<void> main(List<String> arguments) async {
  WidgetsFlutterBinding.ensureInitialized();
  final previousFlutterError = FlutterError.onError;
  FlutterError.onError = (details) {
    AppDiagnostics.record(
      'flutter_error',
      message:
          '${details.exception}\n${details.stack.toString().split("\n").take(8).join("\n")}',
    );
    previousFlutterError?.call(details);
  };
  final dispatcher = WidgetsBinding.instance.platformDispatcher;
  final previousPlatformError = dispatcher.onError;
  dispatcher.onError = (error, stackTrace) {
    AppDiagnostics.record('unhandled_error', message: error);
    return previousPlatformError?.call(error, stackTrace) ?? false;
  };
  if (Platform.isAndroid) {
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setSystemUIOverlayStyle(AppTheme.systemBars(Brightness.dark));
  }
  if (Platform.isWindows) {
    await windowManager.ensureInitialized();
  }
  if (Platform.isAndroid &&
      arguments.firstOrNull == '--android-package-smoke') {
    MediaKit.ensureInitialized();
    await runAndroidPackageSmoke(arguments);
    return;
  }
  if (Platform.isWindows &&
      const {
        '--package-smoke',
        '--package-stream-smoke',
      }.contains(arguments.firstOrNull)) {
    MediaKit.ensureInitialized();
    await runPackageSmoke(arguments);
    return;
  }
  runApp(const AppBootstrap());
}

Future<void> showShutdownFailureDialog({
  required BuildContext? context,
  required Object failure,
  required VoidCallback onRetry,
  required Future<void> Function() onForceDestroy,
}) async {
  if (context == null || !context.mounted) {
    AppDiagnostics.record('shutdown_dialog_unavailable', message: failure);
    await AppDiagnostics.flushShutdownLog();
    await onForceDestroy();
    return;
  }
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => PopScope(
      canPop: false,
      child: AlertDialog(
        title: const Text('尚未安全關閉'),
        content: Text('資料保存或資源釋放尚未完成：$failure\n\n可重試保存，或選擇仍然關閉。尚未保存的變更可能遺失。'),
        actions: [
          TextButton(
            onPressed: () {
              Navigator.pop(dialogContext);
              onRetry();
            },
            child: const Text('重試保存並關閉'),
          ),
          TextButton(
            onPressed: () async {
              AppDiagnostics.record(
                'shutdown_forced_by_user',
                message: failure,
              );
              await AppDiagnostics.flushShutdownLog();
              if (dialogContext.mounted) Navigator.pop(dialogContext);
              await onForceDestroy();
            },
            child: const Text('仍然關閉'),
          ),
        ],
      ),
    ),
  );
}

class AppBootstrap extends StatefulWidget {
  const AppBootstrap({super.key});
  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap>
    with WidgetsBindingObserver, WindowListener {
  final repository = NativeRepository();
  final navigator = GlobalKey<NavigatorState>();
  LocalStore? store;
  Object? error;
  AppDevice device = const AppDevice();
  bool _windowClosing = false, _shutdownDone = false;
  final _shutdownSteps = ShutdownSteps(
    onStage: (label) => ShutdownCoordinator.current.stage.value = label,
  );

  Future<void> _shutdownResources() async {
    await _shutdownSteps.run('store-snapshot', '正在保存目前資料', () async {
      await store?.flush();
    });
    await _shutdownSteps.run(
      'cast',
      '正在停止投放',
      () => CastController.current.stop(closing: true),
    );
    await _shutdownSteps.run('lan', '正在關閉區網連線', () async {
      await LanController.current?.close();
    });
    await _shutdownSteps.run('media', '正在等待媒體工作', () async {
      await MediaLibrary.current?.close();
    });
    await _shutdownSteps.run('store', '正在保存本機資料', () async {
      await store?.flush();
    });
    await _shutdownSteps.run('native', '正在保存下載與站源索引', repository.prepareExit);
    await _shutdownSteps.run(
      'drain',
      '正在等待原生請求結束',
      NativeRequestPool.current.drain,
    );
    await _shutdownSteps.run(
      'native-final',
      '正在確認原生資料已保存',
      repository.prepareExit,
    );
    await _shutdownSteps.run('database', '正在關閉資料庫', () async {
      store?.dispose();
      await store?.closed;
    });
    await _shutdownSteps.run(
      'workers',
      '正在釋放原生工作程序',
      NativeRequestPool.current.close,
    );
    _shutdownDone = true;
  }

  @override
  void onWindowClose() async {
    if (!Platform.isWindows || _windowClosing) return;
    _windowClosing = true;
    MediaLibrary.current?.suspended = true;
    try {
      await ShutdownCoordinator.current.close();
      AppDiagnostics.record('shutdown_complete');
      await AppDiagnostics.flushShutdownLog();
      await windowManager.destroy();
    } catch (failure) {
      AppDiagnostics.record('shutdown_failed', message: failure);
      await AppDiagnostics.flushShutdownLog();
      if (!mounted) return;
      await presentShutdownFailureDialog(
        context: navigator.currentContext,
        failure: failure,
        onRetry: () {
          _windowClosing = false;
          onWindowClose();
        },
        onForceDestroy: windowManager.destroy,
      );
    }
  }

  Future<void> presentShutdownFailureDialog({
    required BuildContext? context,
    required Object failure,
    required VoidCallback onRetry,
    required Future<void> Function() onForceDestroy,
  }) => showShutdownFailureDialog(
    context: context,
    failure: failure,
    onRetry: onRetry,
    onForceDestroy: onForceDestroy,
  );

  @override
  void dispose() {
    windowManager.removeListener(this);
    ShutdownCoordinator.current.unregister(this);
    WidgetsBinding.instance.removeObserver(this);
    final link = LanController.current;
    final library = MediaLibrary.current;
    final localStore = store;
    if (!_shutdownDone) {
      unawaited(() async {
        try {
          await ShutdownCoordinator.current.settle();
          await library?.close();
          await link?.close();
          await localStore?.flush();
          localStore?.dispose();
          await localStore?.closed;
          await NativeRequestPool.current.drain();
          await NativeRequestPool.current.close();
        } catch (failure) {
          AppDiagnostics.record('foreground_close_failed', message: failure);
        }
      }());
    }
    unawaited(
      CastController.current.reset().catchError((Object error) {
        AppDiagnostics.record('cast_reset_failed', message: error);
      }),
    );
    LanController.current?.dispose();
    LanController.current = null;
    MediaLibrary.current?.dispose();
    MediaLibrary.current = null;
    if (_shutdownDone) store?.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (Platform.isWindows) {
      ShutdownCoordinator.current.register(
        this,
        100,
        _shutdownResources,
        label: '正在保存資料並釋放服務',
      );
      windowManager.addListener(this);
      unawaited(windowManager.setPreventClose(true));
    }
    WidgetsBinding.instance.addObserver(this);
    _initialize();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!Platform.isIOS) return;
    final library = MediaLibrary.current;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      if (library != null) {
        library.suspended = true;
        unawaited(library.cancel());
      }
      unawaited(
        NativeRepository(
          background: true,
        ).controlDownloads('pauseAll').catchError((Object _) {}),
      );
    } else if (state == AppLifecycleState.resumed) {
      if (library != null) library.suspended = false;
    }
  }

  SharedPreferences? _prefs;

  Future<void> _checkReleaseUpdate() async {
    final prefs = _prefs;
    if (prefs == null || !mounted) return;
    final current = appVersion.split('+').first.trim();
    if (current.isEmpty) return;
    final dismissed = prefs.getString('updateDismissedTag');
    String? latestTag;
    String? releaseUrl;
    try {
      final client = HttpClient()
        ..connectionTimeout = const Duration(seconds: 8);
      final request = await client.getUrl(
        Uri.parse(
          'https://api.github.com/repos/wajayen/ai_watcher/releases/latest',
        ),
      );
      request.headers.set('User-Agent', 'ai-watcher/$current');
      final response = await request.close();
      if (response.statusCode != 200) {
        client.close();
        return;
      }
      final body = await response.transform(utf8.decoder).join();
      final json = jsonDecode(body) as Map<String, dynamic>;
      latestTag = json['tag_name'] as String?;
      releaseUrl = json['html_url'] as String?;
      client.close();
    } catch (_) {
      return;
    }
    if (!mounted || latestTag == null || releaseUrl == null) return;
    if (latestTag == 'v$current' || dismissed == latestTag) return;
    if (!_releaseTagIsNewer(latestTag, current)) return;
    final navigator = this.navigator.currentState;
    if (navigator == null) return;
    final accepted = await showDialog<String>(
      context: navigator.context,
      builder: (context) => AlertDialog(
        title: const Text('偵測到新版本'),
        content: Text('目前 $current，最新 $latestTag。是否前往下載？'),
        actions: [
          TextButton(
            onPressed: () async {
              await prefs.setString('updateDismissedTag', latestTag!);
              if (context.mounted) Navigator.pop(context, 'dismiss');
            },
            child: const Text('不再提示'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, releaseUrl!),
            child: const Text('前往下載'),
          ),
        ],
      ),
    );
    if (accepted != null && accepted != 'dismiss') await _openRelease(accepted);
  }

  static bool _releaseTagIsNewer(String tag, String current) {
    final latest = RegExp(r'^v(\d+)\.(\d+)\.(\d+)$').firstMatch(tag);
    final cur = RegExp(r'^(\d+)\.(\d+)\.(\d+)$').firstMatch(current);
    if (latest == null || cur == null) return false;
    for (var i = 1; i <= 3; i++) {
      final l = int.parse(latest.group(i)!);
      final c = int.parse(cur.group(i)!);
      if (l != c) return l > c;
    }
    return false;
  }

  Future<void> _openRelease(String url) async {
    try {
      if (Platform.isWindows) {
        await Process.run('cmd', ['/c', 'start', '', url]);
      } else {
        await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
      }
    } catch (_) {}
  }

  Future<void> _initialize() async {
    setState(() {
      error = null;
    });
    try {
      try {
        MediaKit.ensureInitialized();
      } catch (failure) {
        throw AppFailure(
          '播放器元件無法初始化，請使用完整安裝套件重新安裝。',
          code: 'media_initialize',
          cause: failure,
        );
      }
      _prefs = await SharedPreferences.getInstance();
      final preferences = _prefs!;
      device = await AppDevice.detect();
      final localStore = LocalStore(preferences);
      await Future.wait<void>([repository.initialize(), localStore.ready]);
      if (!mounted) {
        localStore.dispose();
        return;
      }
      if (mounted) {
        setState(() {
          store = localStore;
          repository.access = store;
          MediaLibrary.attach(repository, store!);
          LanController.current?.dispose();
          final link = LanController(
            repository,
            store!,
            kind: device.television
                ? 'tv'
                : Platform.isWindows
                ? 'computer'
                : 'phone',
          );
          LanController.current = link;
          link.openPlayback = (request) async {
            final epoch = request.profileEpoch;
            if (ShutdownCoordinator.current.requested ||
                request.cancelled ||
                !mounted ||
                store!.locked ||
                !link.receiving ||
                store!.profileEpoch != epoch ||
                !store!.allowsSource(request.detail.drama.source)) {
              throw StateError('目前使用者無法接收播放');
            }
            await link.playbackHost?.stop();
            if (request.cancelled ||
                !mounted ||
                store!.locked ||
                store!.profileEpoch != epoch ||
                !link.receiving) {
              throw StateError('播放接收已取消');
            }
            final navigation = navigator.currentState;
            if (navigation == null) throw StateError('接收裝置介面尚未就緒');
            unawaited(
              navigation.pushAndRemoveUntil<void>(
                MaterialPageRoute<void>(
                  builder: (_) => PlayerScreen(
                    detail: request.detail,
                    initialIndex: request.index,
                    initialPosition: request.position,
                    repository: repository,
                    store: store!,
                    handoff: request,
                  ),
                ),
                (route) => route.isFirst,
              ),
            );
          };
        });
      }
      unawaited(
        Future<void>.delayed(const Duration(seconds: 2), _checkReleaseUpdate),
      );
    } catch (failure) {
      if (mounted) {
        setState(() {
          error = failure;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => DuanjuApp(
    repository: repository,
    store: store,
    bootstrapError: error?.toString(),
    onRetry: _initialize,
    television: device.television,
    version: device.version,
    navigatorKey: navigator,
  );
}

class DuanjuApp extends StatelessWidget {
  const DuanjuApp({
    super.key,
    required this.repository,
    this.store,
    this.bootstrapError,
    this.onRetry,
    this.television = false,
    this.version = appVersion,
    this.navigatorKey,
  });
  final AppRepository repository;
  final LocalStore? store;
  final String? bootstrapError;
  final VoidCallback? onRetry;
  final bool television;
  final String version;
  final GlobalKey<NavigatorState>? navigatorKey;

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: Listenable.merge([store]),
    builder: (_, _) => _application(),
  );

  Widget _application() => MaterialApp(
    scrollBehavior: const _NoOverscrollScrollBehavior(),
    navigatorKey: navigatorKey,
    navigatorObservers: [appRouteObserver],
    title: appName,
    debugShowCheckedModeBanner: false,
    locale: const Locale('zh', 'TW'),
    supportedLocales: const [Locale('zh', 'TW')],
    localizationsDelegates: GlobalMaterialLocalizations.delegates,
    theme: AppTheme.light,
    darkTheme: AppTheme.dark,
    themeMode: AppTheme.mode(store?.themeMode ?? 'system'),
    builder: (context, child) {
      final mode = store?.displayMode ?? 'auto';
      final tv = mode == 'television' || mode == 'auto' && television;
      final theme = Theme.of(context);
      return AnnotatedRegion<SystemUiOverlayStyle>(
        value: AppTheme.systemBars(theme.brightness),
        child: ColoredBox(
          color: theme.scaffoldBackgroundColor,
          child: AppLayout(
            television: tv,
            version: version,
            child: Theme(
              data: tv ? televisionTheme(theme) : theme,
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(
                    LogicalKeyboardKey.select,
                    includeRepeats: false,
                  ): ActivateIntent(),
                  SingleActivator(
                    LogicalKeyboardKey.gameButtonA,
                    includeRepeats: false,
                  ): ActivateIntent(),
                  SingleActivator(LogicalKeyboardKey.goBack): DismissIntent(),
                },
                child: AnimatedBuilder(
                  animation: ShutdownCoordinator.current.curtainState,
                  builder: (_, _) {
                    final closing =
                        ShutdownCoordinator.current.active.value &&
                        !ShutdownCoordinator.current.curtainSuppressed.value;
                    return Stack(
                      children: [
                        AbsorbPointer(
                          absorbing: closing,
                          child: FocusTraversalGroup(child: child!),
                        ),
                        if (closing)
                          Positioned.fill(
                            child: ColoredBox(
                              color: Color(0x99000000),
                              child: Center(
                                child: Card(
                                  child: Padding(
                                    padding: EdgeInsets.all(24),
                                    child: ValueListenableBuilder<String>(
                                      valueListenable:
                                          ShutdownCoordinator.current.stage,
                                      builder: (_, stage, _) => Text('$stage…'),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        _RegistryRepairBanner(),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      );
    },
    home: store != null
        ? store!.locked
              ? ProfilesScreen(store: store!, locked: true)
              : HomeScreen(
                  key: ValueKey(
                    'profile-${store!.profile.id}-${store!.profileEpoch}',
                  ),
                  repository: repository,
                  store: store!,
                )
        : Scaffold(
            body: Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.play_circle_fill_rounded,
                      color: Color(0xFFFF765F),
                      size: 72,
                    ),
                    const SizedBox(height: 24),
                    Text(
                      bootstrapError ?? '正在開啟$appName',
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 18),
                    ),
                    const SizedBox(height: 24),
                    if (bootstrapError == null)
                      const CircularProgressIndicator()
                    else
                      FilledButton(
                        onPressed: onRetry,
                        child: const Text('重新開啟'),
                      ),
                  ],
                ),
              ),
            ),
          ),
  );
}

class _NoOverscrollScrollBehavior extends ScrollBehavior {
  const _NoOverscrollScrollBehavior();

  @override
  Widget buildOverscrollIndicator(
    BuildContext context,
    Widget child,
    ScrollableDetails details,
  ) => child;
}

class _RegistryRepairBanner extends StatefulWidget {
  const _RegistryRepairBanner();

  @override
  State<_RegistryRepairBanner> createState() => _RegistryRepairBannerState();
}

class _RegistryRepairBannerState extends State<_RegistryRepairBanner> {
  bool _shown = false;

  @override
  Widget build(BuildContext context) {
    final values = SourceRegistryRepair.sources.value;
    if (values.isEmpty || _shown) return const SizedBox.shrink();
    _shown = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('站源 ${values.join('、')} 的登錄階段已自動修復，請重新登入該站源')),
      );
    });
    return const SizedBox.shrink();
  }
}
