import 'dart:convert';

abstract final class NativeAction {
  static const cached = 'cached';
  static const cancelPlayback = 'cancelPlayback';
  static const cancelRead = 'cancelRead';
  static const cancelSourceJob = 'cancelSourceJob';
  static const catalog = 'catalog';
  static const categories = 'categories';
  static const controlDownloadBatch = 'controlDownloadBatch';
  static const controlDownloads = 'controlDownloads';
  static const cover = 'cover';
  static const danmaku = 'danmaku';
  static const detail = 'detail';
  static const downloadDirectory = 'downloadDirectory';
  static const downloads = 'downloads';
  static const enqueueDownloads = 'enqueueDownloads';
  static const fallback = 'fallback';
  static const initialize = 'initialize';
  static const lan = 'lan';
  static const localPlayback = 'localPlayback';
  static const metadata = 'metadata';
  static const moveDownloads = 'moveDownloads';
  static const preload = 'preload';
  static const prepareCover = 'prepareCover';
  static const prepareHandoff = 'prepareHandoff';
  static const rankingBoards = 'rankingBoards';
  static const rankings = 'rankings';
  static const recommendations = 'recommendations';
  static const release = 'release';
  static const resolve = 'resolve';
  static const resourceSettings = 'resourceSettings';
  static const saveResourceSettings = 'saveResourceSettings';
  static const sourceJob = 'sourceJob';
  static const sourceStatus = 'sourceStatus';
  static const storage = 'storage';
  static const suggestions = 'suggestions';
  static const updateSystemProxy = 'updateSystemProxy';
  static const workLease = 'workLease';
}

abstract final class NativeProtocol {
  static const version = 1;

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
  });

  final int version;
  final bool success;
  final Object? data;
  final String? error;
  final String? code;
}
