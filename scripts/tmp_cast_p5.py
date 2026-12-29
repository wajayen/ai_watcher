import pathlib
p = pathlib.Path('lib/cast_tracks.dart')
s = p.read_text(encoding='utf-8')
oldImp = "import 'package:media_kit/media_kit.dart' as mk;"
newImp = "import 'package:dart_cast/dart_cast.dart';\nimport 'package:media_kit/media_kit.dart' as mk;"
assert s.count(oldImp) == 1
s = s.replace(oldImp, newImp)
old = """    if (sameSource && index >= 0 && index < streams.length) return index;
    if (sameSource) throw StateError('選取的軌道已不存在，請重新選擇');"""
new = """    if (sameSource && index >= 0 && index < streams.length) return index;
    if (sameSource) {
      if (streams.isNotEmpty) {
        CastLogger.warning(
          '投放軌道索引 $index 越界，自動改用第 1 條軌道',
        );
        return 0;
      }
      throw StateError('選取的軌道已不存在，請重新選擇');
    }"""
assert s.count(old) == 1
p.write_text(s.replace(old, new), encoding='utf-8')
print('patched item5')
