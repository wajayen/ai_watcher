import 'dart:async';

import 'app_failure.dart';
import 'app_shutdown.dart';
import 'app_diagnostics.dart';
import 'native_protocol.dart';
import 'native_worker.dart';
import 'diagnostic_coalescer.dart';

class NativeCoreTransport {
  static final _lanDiagnostics = DiagnosticCoalescer();
  static const _transientLanCodes = {'lan_network', 'lan_timeout'};
  static String? _diagnosticKey(Map<String, dynamic> input, String code) {
    final lan = input['lan'];
    return input['action'] == NativeAction.lan &&
            input['command'] == 'request' &&
            lan is Map
        ? '${lan['deviceId']}|${lan['path']}|$code'
        : null;
  }

  static const _cancellableActions = {
    'catalog',
    'detail',
    'categories',
    'suggestions',
    'recommendations',
    'metadata',
    'danmaku',
    'preload',
    'prepareHandoff',
  };

  Future<Map<String, dynamic>> request(Map<String, dynamic> input) async {
    final clock = Stopwatch()..start();
    final action = input['action']?.toString() ?? '';
    final drama = input['drama'];
    final source =
        input['source']?.toString() ??
        (drama is Map ? drama['source']?.toString() : null);
    try {
      final result = await _performRequest(input);
      var recovered = 0;
      for (final code in _transientLanCodes) {
        final key = _diagnosticKey(input, code);
        if (key != null) recovered += _lanDiagnostics.forget(key);
      }
      if (recovered > 0) {
        AppDiagnostics.record(
          'lan_transient_recovered',
          metrics: {'suppressed': recovered},
        );
      }
      if ({
        'catalog',
        'detail',
        'resolve',
        'preload',
        'prepareHandoff',
      }.contains(action)) {
        AppDiagnostics.record(
          'native_complete',
          source: source,
          operation: action,
          durationMs: clock.elapsedMilliseconds,
        );
      }
      return result;
    } catch (error) {
      final code = error is AppFailure ? error.code : 'unknown';
      final key = _transientLanCodes.contains(code)
          ? _diagnosticKey(input, code)
          : null;
      final suppressed = key == null ? 0 : _lanDiagnostics.admit(key);
      if (suppressed != null) {
        AppDiagnostics.record(
          'native_failure',
          source: source,
          operation: action,
          stage: error is AppFailure ? error.playbackStage : null,
          code: code,
          durationMs: clock.elapsedMilliseconds,
          message: error,
          metrics: suppressed > 0 ? {'suppressed': suppressed} : const {},
        );
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _performRequest(
    Map<String, dynamic> input,
  ) async {
    final action = input['action'] as String;
    if (ShutdownCoordinator.current.requested &&
        !(action == NativeAction.downloadTransfer &&
            input['command'] == 'describeCancel') &&
        !{
          NativeAction.release,
          NativeAction.cancelRead,
          NativeAction.cancelPlayback,
          NativeAction.workLease,
          NativeAction.downloadMP4,
          NativeAction.prepareExit,
          NativeAction.lan,
          NativeAction.downloads,
          NativeAction.downloadDirectory,
          NativeAction.diagnostics,
        }.contains(action)) {
      throw AppFailure('應用正在關閉，已停止接受新工作', code: 'app_closing');
    }
    try {
      final encoded = await NativeRequestPool.current.request(
        NativeProtocol.encodeRequest(input),
        timeout:
            action == NativeAction.downloadMP4 && input['command'] == 'commit'
            ? const Duration(minutes: 11)
            : action == NativeAction.lan &&
                  input['command'] == 'request' &&
                  input['lan'] is Map &&
                  (input['lan'] as Map)['path'] == 'media/release'
            ? const Duration(seconds: 3)
            : action == NativeAction.lan &&
                  input['command'] == 'request' &&
                  input['lan'] is Map &&
                  (input['lan'] as Map)['path'] == 'status'
            ? const Duration(seconds: 9)
            : _timeoutFor(action),
        lane: action == NativeAction.lan && input['command'] == 'poll'
            ? NativeRequestLane.lanPoll
            : action == NativeAction.lan &&
                  input['command'] == 'request' &&
                  input['lan'] is Map &&
                  (input['lan'] as Map)['path'] == 'status'
            ? NativeRequestLane.lanStatus
            : NativeRequestLane.standard,
        onAbandonedResult: (encoded) => _releaseAbandoned(input, encoded),
        control:
            action == NativeAction.prepareExit ||
            action == NativeAction.cancelRead ||
            action == NativeAction.updateDownloadEnvironment ||
            action == NativeAction.downloadTransfer &&
                {
                  'describeStatus',
                  'describeCancel',
                }.contains(input['command']) ||
            action == NativeAction.downloadMP4 &&
                {
                  'status',
                  'progress',
                  'cancel',
                  'release',
                  'fail',
                  'defer',
                }.contains(input['command']) ||
            action == NativeAction.lan &&
                input['command'] == 'request' &&
                input['lan'] is Map &&
                (input['lan'] as Map)['path'] == 'media/release' ||
            action == NativeAction.lan &&
                {
                  'allow',
                  'configure',
                  'mediaPublish',
                  'mediaUnpublish',
                  'mediaOpen',
                  'mediaClose',
                  'respond',
                  'cancel',
                  'disconnect',
                  'stop',
                }.contains(input['command']) ||
            (action == NativeAction.cached &&
                input['command'] == 'movieProgress'),
      );
      final response = NativeProtocol.decodeResponse(encoded);
      if (response.version != NativeProtocol.version) {
        throw AppFailure(
          '應用與原生核心通訊版本不一致，請使用同一版本的完整安裝包',
          code: 'protocol_version',
        );
      }
      if (!response.success) {
        throw AppFailure(
          response.error ?? '讀取失敗，請重試',
          code: FailurePolicy.canonicalCode(response.code ?? ''),
          source: response.source,
          operation: response.operation ?? action,
          playbackStage: response.playbackStage,
        );
      }
      final data = response.data;
      return data is Map ? Map<String, dynamic>.from(data) : {};
    } on NativeRequestOverload {
      throw AppFailure(
        '本機核心請求較多，請稍後重試',
        code: 'native_busy',
        operation: action,
      );
    } on AppFailure {
      rethrow;
    } on NativeRequestTimeout catch (error) {
      if (error.dispatched) _cancelTimedOutRead(input);
      final read = FailurePolicy.canRepeat(input);
      throw AppFailure(
        !error.dispatched
            ? '請求排隊逾時，尚未執行，請稍後重試'
            : read
            ? '站源回應逾時，請重試'
            : '操作回應逾時，結果尚未確定，請先檢查目前狀態後再操作',
        code: !error.dispatched
            ? 'queue_timeout'
            : read
            ? 'timeout'
            : 'result_uncertain',
        operation: action,
      );
    } on FormatException catch (error, stackTrace) {
      throw AppFailure(
        '本機核心回傳的資料格式無效',
        code: 'invalid_response',
        cause: error,
        stackTrace: stackTrace,
      );
    } on TypeError catch (error, stackTrace) {
      throw AppFailure(
        '本機核心回傳的資料欄位無效',
        code: 'invalid_response',
        cause: error,
        stackTrace: stackTrace,
      );
    } catch (error, stackTrace) {
      throw AppFailure(
        '本機核心載入失敗，請使用完整安裝套件重新安裝',
        code: 'native_core_error',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  Duration _timeoutFor(String action) => Duration(
    seconds: action == 'updateDownloadEnvironment'
        ? 5
        : action == 'moveDownloads'
        ? 620
        : action == 'danmaku'
        ? 15
        : action == 'preload'
        ? 20
        : 70,
  );

  Future<void> _releaseAbandoned(
    Map<String, dynamic> input,
    String encoded,
  ) async {
    final response = NativeProtocol.decodeResponse(encoded);
    if (!response.success || response.version != NativeProtocol.version) return;
    final data = response.data;
    final session = data is Map ? data['session'] : null;
    final cleanup = <Map<String, dynamic>>[
      if (input['action'] == NativeAction.downloadTransfer &&
          input['command'] == 'describeStart' &&
          data is Map &&
          data['operation'] is String)
        {
          'action': NativeAction.downloadTransfer,
          'command': 'describeCancel',
          'jobId': data['operation'],
        },
      if (input['action'] == NativeAction.lan &&
          input['command'] == 'mediaOpen' &&
          input['lan'] is Map)
        {
          'action': NativeAction.lan,
          'command': 'mediaClose',
          'lan': {
            'generation': (input['lan'] as Map)['generation'],
            'token': (input['lan'] as Map)['token'],
          },
        },
      if (session is String &&
          session.isNotEmpty &&
          input['action'] == NativeAction.downloadMP4 &&
          {'begin', 'next'}.contains(input['command']))
        {
          'action': NativeAction.downloadMP4,
          'command': 'release',
          'jobId': input['command'] == 'next' && data is Map
              ? data['id']
              : input['jobId'],
          'session': session,
        },
      if (session is String &&
          session.isNotEmpty &&
          input['action'] != NativeAction.downloadMP4)
        {'action': NativeAction.release, 'session': session},
      if (input['action'] == NativeAction.workLease &&
          input['command'] == 'start')
        {
          'action': NativeAction.workLease,
          'jobId': input['jobId'],
          'command': 'end',
        },
    ];
    for (final operation in cleanup) {
      try {
        final result = await NativeRequestPool.current.request(
          NativeProtocol.encodeRequest(operation),
          control: true,
        );
        final released = NativeProtocol.decodeResponse(result);
        if (!released.success) throw StateError(released.error ?? '資源回收失敗');
        AppDiagnostics.record(
          'native_abandoned_released',
          operation: input['action'] as String?,
        );
      } catch (error) {
        AppDiagnostics.record(
          'native_abandoned_release_failed',
          operation: input['action'] as String?,
          message: error,
        );
      }
    }
  }

  void _cancelTimedOutRead(Map<String, dynamic> input) {
    final session = input['session'];
    final sequence = input['sequence'];
    if (session is! String ||
        sequence is! int ||
        !_cancellableActions.contains(input['action'])) {
      return;
    }
    unawaited(() async {
      try {
        await NativeRequestPool.current.request(
          NativeProtocol.encodeRequest({
            'action': NativeAction.cancelRead,
            'session': session,
            'sequence': sequence,
          }),
          control: true,
          timeout: const Duration(seconds: 10),
        );
      } catch (_) {}
    }());
  }
}
