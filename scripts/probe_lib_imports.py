s = open('lib/media_library.dart', encoding='utf-8').read()
print(repr([l for l in s.split('\n') if l.startswith('import')]))
