import io, sys
p = r'C:\ai\code\ai_watcher\lib\lan_sync_models.dart'
s = io.open(p, encoding='utf-8').read()
old = """  lanText(row['title'], 300);
  final tags = row['tags'] ?? [];
  if (tags is! List || tags.length > 32) {
    throw const FormatException('劇目標籤無效');
  }
  for (final tag in tags) {
    lanText(tag, 100);
  }
"""
new = """  final rawTitle = lanText(row['title'], 1200, empty: true).trim();
  var title = rawTitle.isEmpty
      ? (sourceId.isNotEmpty ? sourceId : id)
      : rawTitle;
  if (title.length > 300) title = title.substring(0, 300);
  row['title'] = title;
  final tags = row['tags'] ?? [];
  if (tags is! List || tags.length > 32) {
    throw const FormatException('劇目標籤無效');
  }
  final cleanTags = tags
      .whereType<String>()
      .where((tag) => tag.trim().isNotEmpty)
      .map((tag) => tag.length <= 100 ? tag : tag.substring(0, 100))
      .take(32)
      .toList();
  row['tags'] = cleanTags;
  for (final tag in cleanTags) {
    lanText(tag, 100);
  }
"""
assert s.count(old) == 1, 'title block not found'
s = s.replace(old, new)
io.open(p, 'w', encoding='utf-8', newline='').write(s)

p2 = r'C:\ai\code\ai_watcher\lib\lan_sync.dart'
s2 = io.open(p2, encoding='utf-8').read()
old2 = """      if (run == _run && epoch == store.profileEpoch) {
        syncMessage = failure.toString();
      }
"""
new2 = """      if (run == _run && epoch == store.profileEpoch) {
        syncMessage = failure is FormatException
            ? '同步資料格式異常：${failure.message}'
            : failure.toString();
      }
"""
assert s2.count(old2) == 1, 'syncMessage block not found'
s2 = s2.replace(old2, new2)
io.open(p2, 'w', encoding='utf-8', newline='').write(s2)
print('OK')
