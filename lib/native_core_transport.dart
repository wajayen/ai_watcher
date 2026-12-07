import 'dart:async';

import 'app_failure.dart';
import 'native_protocol.dart';
import 'native_worker.dart';

class NativeCoreTransport {
  static const _cancellableActions = {
    'catalog',
    'categories',
    'suggestions',
    'recommendations',
    'metadata',
    'danmaku',
    'preload',
    'prepareHandoff',
  };

  Future<Map<String, dynamic>> request(Map<String, dynamic> input) async {
    final action = input['action'] as String;
    try {
      final encoded = await NativeRequestPool.current
          .request(
            NativeProtocol.encodeRequest(input),
            control:
                action == NativeAction.cancelRead ||
                (action == NativeAction.cached &&
                    input['command'] == 'movieProgress'),
          )
          .timeout(_timeoutFor(action));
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
          code: response.code ?? '',
          source: response.source,
          operation: response.operation,
          playbackStage: response.playbackStage,
        );
      }
      final data = response.data;
      return data is Map ? Map<String, dynamic>.from(data) : {};
    } on AppFailure {
      rethrow;
    } on TimeoutException {
      _cancelTimedOutRead(input);
      throw AppFailure('站源回應逾時，請重試');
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
    seconds: action == 'moveDownloads'
        ? 620
        : action == 'danmaku'
        ? 15
        : action == 'preload'
        ? 20
        : 70,
  );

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
        await NativeRequestPool.current
            .request(
              NativeProtocol.encodeRequest({
                'action': NativeAction.cancelRead,
                'session': session,
                'sequence': sequence,
              }),
              control: true,
            )
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }());
  }
}
