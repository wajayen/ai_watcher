import 'dart:async';
import 'dart:collection';
import 'dart:io';

import 'package:flutter_inappwebview/flutter_inappwebview.dart';

import 'app_failure.dart';
import 'models.dart';

class AgeMediaResolver {
  HeadlessInAppWebView? _view;
  Completer<List<String>?>? _pending;
  int _generation = 0;

  Future<void> cancel() async {
    _generation++;
    final pending = _pending;
    _pending = null;
    if (pending != null && !pending.isCompleted) pending.complete(null);
    final view = _view;
    _view = null;
    await view?.dispose();
  }

  Future<PlaybackPlan> resolve(Drama drama, Episode episode) async {
    await cancel();
    if (!Platform.isAndroid && !Platform.isWindows) {
      throw AppFailure('AGE 網頁解析目前支援 Android 與 Windows');
    }
    final page = Uri.tryParse(episode.raw['pageUrl']?.toString() ?? '');
    final match = page == null
        ? null
        : RegExp(r'^/play/(\d{1,12})/\d{1,4}/\d{1,5}/?$').firstMatch(page.path);
    if (page?.scheme != 'https' ||
        page?.host != 'www.agedm.io' ||
        match == null ||
        drama.id != 'agedm:${match[1]}') {
      throw AppFailure('AGE 分集播放頁無效');
    }
    final generation = _generation;
    final pending = Completer<List<String>?>();
    _pending = pending;
    final result = pending.future.timeout(
      const Duration(seconds: 40),
      onTimeout: () => null,
    );
    void capture(String value, String referer, String agent) {
      final uri = Uri.tryParse(value);
      if (uri == null ||
          !{'https', 'http'}.contains(uri.scheme) ||
          uri.userInfo.isNotEmpty ||
          uri.host.isEmpty ||
          uri.host == 'localhost' ||
          InternetAddress.tryParse(uri.host) != null ||
          !RegExp(r'\.(m3u8|mp4)$', caseSensitive: false).hasMatch(uri.path) ||
          generation != _generation ||
          pending.isCompleted)
        return;
      pending.complete([uri.toString(), referer, agent]);
    }

    final view = HeadlessInAppWebView(
      initialUrlRequest: URLRequest(url: WebUri(page.toString())),
      initialSettings: InAppWebViewSettings(
        javaScriptEnabled: true,
        mediaPlaybackRequiresUserGesture: false,
        allowsInlineMediaPlayback: true,
        javaScriptCanOpenWindowsAutomatically: false,
        supportMultipleWindows: false,
        cacheEnabled: false,
        incognito: true,
        blockNetworkImage: true,
        useOnLoadResource: true,
        contentBlockers: [
          ContentBlocker(
            trigger: ContentBlockerTrigger(
              urlFilter: '.*',
              resourceType: [
                ContentBlockerTriggerResourceType.IMAGE,
                ContentBlockerTriggerResourceType.SVG_DOCUMENT,
              ],
            ),
            action: ContentBlockerAction(type: ContentBlockerActionType.BLOCK),
          ),
        ],
      ),
      initialUserScripts: UnmodifiableListView([
        UserScript(
          source: _captureScript,
          injectionTime: UserScriptInjectionTime.AT_DOCUMENT_START,
          forMainFrameOnly: false,
        ),
      ]),
      onWebViewCreated: (controller) {
        controller.addJavaScriptHandler(
          handlerName: 'ageMedia',
          callback: (args) {
            if (args.length >= 3)
              capture(
                args[0].toString(),
                args[1].toString(),
                args[2].toString(),
              );
            return null;
          },
        );
      },
      onPermissionRequest: (_, request) async => PermissionResponse(
        resources: request.resources,
        action: PermissionResponseAction.DENY,
      ),
    );
    _view = view;
    try {
      await view.run().timeout(const Duration(seconds: 15));
      final media = await result;
      if (media == null || generation != _generation)
        throw AppFailure('AGE 播放解析逾時或已取消，請重試');
      final cookies = await CookieManager.instance().getCookies(
        url: WebUri(media[0]),
      );
      final referer = Uri.tryParse(media[1]);
      return PlaybackPlan(
        url: media[0],
        mimeType: Uri.parse(media[0]).path.toLowerCase().endsWith('.m3u8')
            ? 'application/vnd.apple.mpegurl'
            : 'video/mp4',
        headers: {
          if (referer != null && {'http', 'https'}.contains(referer.scheme))
            'Referer': referer.toString(),
          if (media[2].isNotEmpty) 'User-Agent': media[2],
          if (cookies.isNotEmpty)
            'Cookie': cookies
                .map((cookie) => '${cookie.name}=${cookie.value}')
                .join('; '),
        },
        session: 'age-web:${DateTime.now().microsecondsSinceEpoch}',
        expiresAt: DateTime.now()
            .add(const Duration(minutes: 2))
            .millisecondsSinceEpoch,
      );
    } on AppFailure {
      rethrow;
    } catch (_) {
      throw AppFailure('AGE 網頁解析無法啟動；Windows 請確認已安裝 WebView2 Runtime');
    } finally {
      if (!pending.isCompleted) pending.complete(null);
      if (identical(_view, view)) {
        _view = null;
        _pending = null;
        await view.dispose();
      }
    }
  }

  static const _captureScript = r'''
(() => {
  const report = value => {
    try {
      const address = new URL(String(value), location.href).href;
      const send = () => window.flutter_inappwebview?.callHandler('ageMedia', address, location.href, navigator.userAgent);
      send(); window.addEventListener('flutterInAppWebViewPlatformReady', send, {once:true});
    } catch (_) {}
  };
  const fetchOriginal = window.fetch;
  if (fetchOriginal) window.fetch = function(input, ...rest) { report(input?.url || input); return fetchOriginal.call(this, input, ...rest); };
  const open = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function(method, url, ...rest) { report(url); return open.call(this, method, url, ...rest); };
  const descriptor = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
  if (descriptor?.set) Object.defineProperty(HTMLMediaElement.prototype, 'src', {...descriptor, set(value) { report(value); return descriptor.set.call(this, value); }});
  const scan = () => document.querySelectorAll('video,source').forEach(node => report(node.currentSrc || node.src));
  new MutationObserver(scan).observe(document, {childList:true, subtree:true, attributes:true, attributeFilter:['src']});
  setInterval(scan, 500);
})();
''';
}
