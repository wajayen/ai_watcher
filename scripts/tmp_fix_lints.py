import pathlib
fixes = [
 (r"C:\ai\code\ai_watcher\lib\subtitle_search.dart", [
  ("  if (detailResponse.statusCode != 200)\n    throw FormatException('詳情頁 HTTP ${detailResponse.statusCode}');",
   "  if (detailResponse.statusCode != 200) {\n    throw FormatException('詳情頁 HTTP ${detailResponse.statusCode}');\n  }"),
  ("  if (prepareResponse.statusCode != 200)\n    throw FormatException('下載準備 HTTP ${prepareResponse.statusCode}');",
   "  if (prepareResponse.statusCode != 200) {\n    throw FormatException('下載準備 HTTP ${prepareResponse.statusCode}');\n  }"),
  ("  if (fileResponse.statusCode != 200)\n    throw FormatException('下載回傳 HTTP ${fileResponse.statusCode}');",
   "  if (fileResponse.statusCode != 200) {\n    throw FormatException('下載回傳 HTTP ${fileResponse.statusCode}');\n  }"),
  ("      if (response.statusCode != 200)\n        throw FormatException(\n          '${candidate.site} 下載回傳 HTTP ${response.statusCode}',\n        );",
   "      if (response.statusCode != 200) {\n        throw FormatException(\n          '${candidate.site} 下載回傳 HTTP ${response.statusCode}',\n        );\n      }"),
  ("    if (bytes.length > subtitleImportLimit)\n      throw const FormatException('字幕檔案超過 4 MB');",
   "    if (bytes.length > subtitleImportLimit) {\n      throw const FormatException('字幕檔案超過 4 MB');\n    }"),
 ]),
 (r"C:\ai\code\ai_watcher\test\lan_foreground_start_test.dart", [
  ("      if (generation.isEmpty || data['generation'] != generation)\n        return {'alive': false};",
   "      if (generation.isEmpty || data['generation'] != generation) {\n        return {'alive': false};\n      }"),
 ]),
]
for path, pairs in fixes:
 p = pathlib.Path(path)
 t = p.read_text(encoding='utf-8')
 for old, new in pairs:
  assert old in t, (path, old[:40])
  t = t.replace(old, new, 1)
 p.write_text(t, encoding='utf-8')
 print('fixed', path)
