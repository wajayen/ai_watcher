import pathlib
fmt = pathlib.Path('lib/cast_playback_format.dart')
s = fmt.read_text(encoding='utf-8')
old = """  static CastMediaType fromUrl(String rawUrl) {"""
new = """  /// 依回應 Content-Type 判定容器；空值或未知回傳 null。
  static CastMediaType? fromContentType(String mimeType) {
    final mime = mimeType.split(';').first.trim().toLowerCase();
    return switch (mime) {
      'video/mp4' || 'application/mp4' => CastMediaType.mp4,
      'video/x-matroska' || 'video/matroska' => CastMediaType.mkv,
      'video/mp2t' => CastMediaType.mpegTs,
      'application/vnd.apple.mpegurl' ||
      'application/x-mpegurl' ||
      'audio/mpegurl' ||
      'audio/x-mpegurl' => CastMediaType.hls,
      _ => null,
    };
  }

  static CastMediaType fromUrl(String rawUrl) {"""
assert s.count(old) == 1
fmt.write_text(s.replace(old, new), encoding='utf-8')

ctl = pathlib.Path('lib/cast_controller.dart')
c = ctl.read_text(encoding='utf-8')
oldA = """      } catch (initialError) {
        checkCurrent();
        if (!CastPlaybackFormat.shouldRetryWithH264(
          protocol: device.protocol,
          mediaType: mediaType,
          state: session.state,
        )) {
          rethrow;
        }"""
newA = """      } catch (initialError) {
        checkCurrent();
        var guessedRecovered = false;
        final guessedType = CastPlaybackFormat.fromContentType(plan.mimeType);
        if (guessedType != null && guessedType != mediaType) {
          try {
            await session.loadMedia(CastMedia(
              url: mediaUrl,
              type: guessedType,
              httpHeaders: mediaHeaders,
              title: title,
              startPosition: startPosition,
              duration: knownDuration,
              subtitles: prepared?.selectedSubtitle == null
                  ? const []
                  : [prepared!.selectedSubtitle!],
              defaultSubtitle: prepared?.selectedSubtitle,
            ));
            checkCurrent();
            await _waitForPlayableState(session);
            mediaType = guessedType;
            guessedRecovered = true;
          } catch (_) {
            // Content-Type 猜測載入也失敗，繼續走 H.264 轉碼備援
          }
        }
        if (!guessedRecovered &&
            !CastPlaybackFormat.shouldRetryWithH264(
          protocol: device.protocol,
          mediaType: mediaType,
          state: session.state,
        )) {
          rethrow;
        }"""
assert c.count(oldA) == 1, ('A', c.count(oldA))
c = c.replace(oldA, newA)
oldB = """        await prepared?.dispose();
        prepared = null;
        checkCurrent();
        prepared = await CastMediaPreparer.start(
          plan: plan,"""
newB = """        if (!guessedRecovered) {
        await prepared?.dispose();
        prepared = null;
        checkCurrent();
        prepared = await CastMediaPreparer.start(
          plan: plan,"""
assert c.count(oldB) == 1, ('B', c.count(oldB))
c = c.replace(oldB, newB)
oldC = """        } catch (fallbackError) {
          throw StateError(
            'Chromecast 原始 HLS 載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）',
          );
        }
      }"""
newC = """        } catch (fallbackError) {
          throw StateError(
            'Chromecast 原始 HLS 載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）',
          );
        }
        }
      }"""
assert c.count(oldC) == 1, ('C', c.count(oldC))
c = c.replace(oldC, newC)
ctl.write_text(c, encoding='utf-8')
print('patched item3')
