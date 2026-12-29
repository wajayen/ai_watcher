import pathlib
newfile = pathlib.Path('lib/cast_error_text.dart')
newfile.write_text("""/// 投放失敗錯誤的繁體中文對照表：常見 HTTP／TLS／超時錯誤轉為中文提示，
/// 其餘錯誤保留原文（僅去除 Bad state: 前綴）。
String castErrorText(Object error) {
  final raw = error.toString();
  final lowered = raw.toLowerCase();
  if (lowered.contains('http 403') || lowered.contains('httpstatus:403')) {
    return '站源回傳 HTTP 403，已被防火牆攔截，請稍後重試或改用其他分流';
  }
  if (lowered.contains('http 404')) {
    return '站源回傳 HTTP 404，該播放地址已失效';
  }
  if (lowered.contains('http 5')) {
    return '站源回傳 HTTP 5xx 錯誤，請稍後再試';
  }
  if (lowered.contains('tls') || lowered.contains('handshake')) {
    return 'TLS 連線握手失敗，網路可能不通';
  }
  if (lowered.contains('timeout') || lowered.contains('逾時')) {
    return '連線逾時，請檢查網路連線';
  }
  if (lowered.contains('formatexception')) {
    return '站源回傳格式無法解析';
  }
  if (raw.startsWith('Bad state: ')) {
    return raw.substring('Bad state: '.length).trim();
  }
  return raw;
}
""", encoding='utf-8')

p = pathlib.Path('lib/cast_dialog.dart')
s = p.read_text(encoding='utf-8')
oldImp = "import 'cast_controller.dart';"
assert s.count(oldImp) == 1
s = s.replace(oldImp, "import 'cast_controller.dart';\nimport 'cast_error_text.dart';")
pairs = [
  ("_error = '無法投放：$error'", "_error = '無法投放：${castErrorText(error)}'"),
  ("_error = '跳轉失敗：$error'", "_error = '跳轉失敗：${castErrorText(error)}'"),
  ("setState(() => _error = '調整電視音量失敗：$error');", "setState(() => _error = '調整電視音量失敗：${castErrorText(error)}');"),
  ("_error = '控制失敗：$error'", "_error = '控制失敗：${castErrorText(error)}'"),
  ("_error = '停止投放失敗：$error'", "_error = '停止投放失敗：${castErrorText(error)}'"),
]
for old, new in pairs:
  assert s.count(old) == 1, (old, s.count(old))
  s = s.replace(old, new)
p.write_text(s, encoding='utf-8')
print('patched item6')
