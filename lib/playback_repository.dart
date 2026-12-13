import 'app_failure.dart';
import 'danmaku_models.dart';
import 'models.dart';

mixin PlaybackRepository {
  Future<PlaybackPlan?> prepareHandoff(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => preload(drama, episode, quality: quality);
  Future<void> cancelHandoff() async {}
  Future<void> cancelPreload() async {}
  Future<PlaybackPlan?> preload(
    Drama drama,
    Episode episode, {
    int quality = 0,
    bool online = false,
  }) async => null;
  Future<void> cancelDanmaku() async {}
  Future<DanmakuPage> danmaku(
    PlaybackPlan plan, {
    required int startMs,
    required int durationMs,
  }) async => throw AppFailure('目前環境不支援彈幕');
  Future<PlaybackPlan?> localPlayback(Drama drama, Episode episode) async =>
      null;
  Future<PlaybackPlan?> downloadedPlayback(
    Drama drama,
    Episode episode,
  ) async => null;
  bool get canUseDownloadedPlayback => true;
  Future<PlaybackPlan?> preferredDownloadedPlayback(
    Drama drama,
    Episode episode, {
    PlaybackPlan? current,
  }) async {
    if (!canUseDownloadedPlayback) {
      if (current?.local == true || current?.origin == PlaybackOrigin.lan) {
        throw AppFailure('目前使用者沒有使用下載影片的權限');
      }
      return null;
    }
    if (current?.local == true) return current;
    try {
      final local = await localPlayback(drama, episode);
      if (local?.local == true) return local;
      if (local != null) await release(local.session);
    } on AppFailure catch (failure) {
      if (failure.code != 'local_media') rethrow;
    }
    if (current?.origin == PlaybackOrigin.lan) return current;
    try {
      return await downloadedPlayback(drama, episode);
    } on AppFailure catch (failure) {
      if (failure.code != 'local_media') rethrow;
      return null;
    }
  }

  Future<PlaybackPlan> resolveOnline(
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => resolve(drama, episode, quality: quality);
  Future<PlaybackPlan> resolve(Drama drama, Episode episode, {int quality = 0});
  Future<PlaybackPlan> recoverPlayback(
    PlaybackPlan failed,
    Drama drama,
    Episode episode, {
    int quality = 0,
  }) => resolve(drama, episode, quality: quality);
  Future<PlaybackPlan> fallback(PlaybackPlan current);
  Future<void> cancelPlayback();
  Future<void> release(String session);
}
