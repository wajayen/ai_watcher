import 'dart:convert';

import 'native_actions.g.dart';
export 'native_actions.g.dart';

abstract final class NativeProtocol {
  static const version = 1;
  static const actions = NativeAction.values;

  static String encodeRequest(Map<String, dynamic> request) {
    final action = request['action'];
    if (action is! String || !actions.contains(action)) {
      throw const FormatException('原生核心操作不在通訊協定中');
    }
    return jsonEncode({'protocolVersion': version, ...request});
  }

  static NativeResponse decodeResponse(String encoded) {
    final decoded = jsonDecode(encoded);
    if (decoded is! Map) {
      throw const FormatException('原生核心回應不是物件');
    }
    final response = Map<String, dynamic>.from(decoded);
    final protocolVersion = response['protocolVersion'];
    final success = response['ok'];
    if (protocolVersion is! int || success is! bool) {
      throw const FormatException('原生核心回應缺少協定欄位');
    }
    return NativeResponse(
      version: protocolVersion,
      success: success,
      data: response['data'],
      error: response['error'] as String?,
      code: response['code'] as String?,
      source: response['source'] as String?,
      operation: response['operation'] as String?,
      playbackStage: response['playbackStage'] as String?,
    );
  }
}

class NativeResponse {
  const NativeResponse({
    required this.version,
    required this.success,
    required this.data,
    required this.error,
    required this.code,
    required this.source,
    required this.operation,
    this.playbackStage,
  });

  final int version;
  final bool success;
  final Object? data;
  final String? error;
  final String? code;
  final String? source;
  final String? operation;
  final String? playbackStage;
}
