import pathlib
p = pathlib.Path('native/core/provider_hongguo_bytevc2_test.go')
s = p.read_bytes().decode('utf-8')
old = "kbQTfnl4eX96eHlnQUAaHh0YIi56e35+e3tmZkJDHR8cGBQ+ABseHhsbJl9OTmFIDw=="
new = "kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A9rLy+TNig=="
assert s.count(old) == 2
p.write_bytes(s.replace(old, new).encode('utf-8'))
print('ok')
