import pathlib
p = pathlib.Path('lib/lan_file_transfer.dart')
t = p.read_text(encoding='utf-8')
old = "    String? token, localID;\n"
assert t.count(old) == 1
t = t.replace(old, "    String? token;\n    var localID = '';\n")
old2 = "      if (!saved && localID != null) {\n"
assert t.count(old2) == 1
t = t.replace(old2, "      if (!saved && localID.isNotEmpty) {\n")
p.write_text(t, encoding='utf-8')
print('fixed localID typing')
