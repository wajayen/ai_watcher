import 'dart:convert';
import 'package:charset/charset.dart';
import 'dart:typed_data';

const subtitleImportLimit = 4 * 1024 * 1024;

Future<String?> readSubtitle(
  Stream<List<int>> chunks, {
  bool Function()? isCurrent,
}) async {
  if (isCurrent != null && !isCurrent()) return null;
  final bytes = BytesBuilder(copy: true);
  await for (final chunk in chunks) {
    if (isCurrent != null && !isCurrent()) return null;
    if (chunk.length > subtitleImportLimit - bytes.length) {
      throw const FormatException('字幕檔案超過 4 MB');
    }
    bytes.add(chunk);
  }
  if (isCurrent != null && !isCurrent()) return null;
  return decodeSubtitle(bytes.takeBytes());
}

String decodeSubtitle(Uint8List bytes) {
  if (bytes.isEmpty || bytes.length > subtitleImportLimit) {
    throw const FormatException('字幕檔案為空或超過 4 MB');
  }
  String text;
  if (bytes.length >= 2 &&
      ((bytes[0] == 0xff && bytes[1] == 0xfe) ||
          (bytes[0] == 0xfe && bytes[1] == 0xff))) {
    if (bytes.length.isOdd) throw const FormatException('UTF-16 字幕內容不完整');
    final data = ByteData.sublistView(bytes);
    final endian = bytes[0] == 0xff ? Endian.little : Endian.big;
    text = String.fromCharCodes([
      for (var i = 2; i < bytes.length; i += 2) data.getUint16(i, endian),
    ]);
  } else {
    text = _decodeSubtitleBytes(bytes);
  }
  text = text.replaceFirst(RegExp(r'^\uFEFF'), '');
  if (text.contains('\u0000') ||
      !(text.trimLeft().startsWith('WEBVTT') ||
          text.contains('[Script Info]') ||
          RegExp(r'\d{1,2}:\d{2}[:.]\d{2}[,.]\d{3}\s*-->').hasMatch(text))) {
    throw const FormatException('請選擇 UTF-8 或 UTF-16 的 SRT、VTT、ASS 字幕');
  }
  return text;
}


String _decodeSubtitleBytes(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    // 射手網等舊站字幕多為 GBK/CP950，UTF-8 解碼失敗時改用 GBK。
    return gbk.decode(bytes, allowMalformed: true);
  }
}

class SubtitleImportBudget {
  int _used = 0;
  bool get available => _used < 16;
  void consume() {
    if (!available) throw StateError('請重新開啟播放器後再匯入字幕');
    _used++;
  }
}

