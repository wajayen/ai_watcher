import 'dart:async';
import 'dart:io';

enum FailureDisposition { retry, verify, conditions, repair, cancelled }

abstract final class FailurePolicy {
  static const _reads = {
    'cached',
    'catalog',
    'categories',
    'suggestions',
    'recommendations',
    'metadata',
    'danmaku',
    'detail',
    'downloads',
    'storage',
    'sourceStatus',
    'resourceSettings',
    'rankingBoards',
    'rankings',
    'diagnostics',
    'downloadDirectory',
    'cachedRecommendations',
  };
  static bool canRepeat(Map<String, dynamic> request) =>
      _reads.contains(request['action']) ||
      request['action'] == 'workLease' && (request['command'] ?? '') == '' ||
      request['action'] == 'lan' && request['command'] == 'poll' ||
      request['action'] == 'lan' &&
          request['command'] == 'request' &&
          request['lan'] is Map &&
          (request['lan'] as Map)['path'] == 'status';
  static String canonicalCode(String code) => switch (code) {
    'native_overload' => 'native_busy',
    'request_timeout' => 'timeout',
    _ => code,
  };
  static FailureDisposition classify(Object error) {
    if (error is AppFailure) {
      if (error._disposition != null) return error._disposition;
      final code = canonicalCode(error.code);
      if ({'result_uncertain', 'verification_required'}.contains(code)) {
        return FailureDisposition.verify;
      }
      if ({'app_closing', 'cancelled', 'operation_cancelled'}.contains(code)) {
        return FailureDisposition.cancelled;
      }
      if ({
        'environment_unknown',
        'storage_low',
        'download_conditions',
        'network_wait',
        'metered',
        'charging',
      }.contains(code)) {
        return FailureDisposition.conditions;
      }
      if (code == 'native_worker') {
        return _reads.contains(error.operation)
            ? FailureDisposition.retry
            : FailureDisposition.verify;
      }
      if ({
        'network',
        'timeout',
        'native_busy',
        'queue_timeout',
        'environment_unavailable',
        'notification',
      }.contains(code)) {
        return FailureDisposition.retry;
      }
      return FailureDisposition.repair;
    }
    if (error is TimeoutException || error is SocketException) {
      return FailureDisposition.retry;
    }
    if (error is FileSystemException &&
        {28, 112}.contains(error.osError?.errorCode)) {
      return FailureDisposition.conditions;
    }
    return FailureDisposition.repair;
  }
}

class AppFailure implements Exception {
  AppFailure(
    this.message, {
    this.code = '',
    this.source,
    this.operation,
    this.playbackStage,
    this.cause,
    this.stackTrace,
    this._disposition,
  });
  final FailureDisposition? _disposition;
  FailureDisposition get disposition => FailurePolicy.classify(this);
  final String message;
  final String code;
  final String? source;
  final String? operation;
  final String? playbackStage;
  final Object? cause;
  final StackTrace? stackTrace;
  @override
  String toString() => message;
}
