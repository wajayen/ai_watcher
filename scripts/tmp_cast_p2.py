import pathlib
p = pathlib.Path('lib/cast_playback_format.dart')
s = p.read_text(encoding='utf-8')
old = """  static bool shouldRetryWithH264({
    required CastProtocol protocol,
    required CastMediaType mediaType,
    required SessionState state,
  }) =>
      protocol == CastProtocol.chromecast &&
      mediaType == CastMediaType.hls &&
      state != SessionState.disconnected;"""
new = """  /// Chromecast 載入失敗時一律啟動一次 H.264 相容轉碼重試：
  /// 除 HLS 外，MKV 內嵌 HEVC／AV1 等舊電視不支援的編碼也能由此路救援。
  static bool shouldRetryWithH264({
    required CastProtocol protocol,
    required CastMediaType mediaType,
    required SessionState state,
  }) =>
      protocol == CastProtocol.chromecast &&
      state != SessionState.disconnected;"""
assert s.count(old) == 1
p.write_text(s.replace(old, new), encoding='utf-8')
print('patched item2')
