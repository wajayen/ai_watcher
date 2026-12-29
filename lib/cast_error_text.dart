/// 投放失敗錯誤的繁體中文對照表：常見 HTTP／TLS／超時錯誤轉為中文提示，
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
