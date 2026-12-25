s = open('lib/media_exports.dart', encoding='utf-8').read()
i = s.find('packSeasonZip')
seg = s[i-40:i+2400]
print(repr(seg))
