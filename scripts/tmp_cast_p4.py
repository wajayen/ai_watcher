import pathlib
p = pathlib.Path('lib/cast_playback_format.dart')
s = p.read_text(encoding='utf-8')
old = """      protocol == CastProtocol.chromecast && state != SessionState.disconnected;"""
new = """      (protocol == CastProtocol.chromecast || protocol == CastProtocol.dlna) &&
      state != SessionState.disconnected;"""
assert s.count(old) == 1
p.write_text(s.replace(old, new), encoding='utf-8')
oldDoc = '/// Chromecast 載入失敗時一律啟動一次 H.264 相容轉碼重試：'
newDoc = '/// Chromecast 與 DLNA 載入失敗時一律啟動一次 H.264 相容轉碼重試：'
assert s.count(oldDoc) == 1
p.write_text(p.read_text(encoding='utf-8').replace(oldDoc, newDoc), encoding='utf-8')
ctl = pathlib.Path('lib/cast_controller.dart')
c = ctl.read_text(encoding='utf-8')
oldMsg = "'Chromecast 原始 HLS 載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）'"
newMsg = "'投放裝置原始載入失敗（$initialError）；H.264 相容轉碼重試失敗（$fallbackError）'"
assert c.count(oldMsg) == 1
ctl.write_text(c.replace(oldMsg, newMsg), encoding='utf-8')
print('patched item4')
