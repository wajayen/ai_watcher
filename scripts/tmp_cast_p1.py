import pathlib
p = pathlib.Path('lib/native_chromecast_session.dart')
s = p.read_text(encoding='utf-8')
old = """      tracks.add({
        'id': id,
        'url': proxy.registerSubtitle(subtitleUrl, headers: media.httpHeaders),
        'label': subtitle.label,
        'language': subtitle.language,
      });"""
new = """      String registeredSubtitleUrl = subtitleUrl;
      try {
        registeredSubtitleUrl = proxy.registerSubtitle(
          subtitleUrl,
          headers: media.httpHeaders,
        );
      } catch (error) {
        CastLogger.warning(
          'Chromecast 字幕代理註冊失敗，改用原始字幕 URL：$error',
        );
      }
      tracks.add({
        'id': id,
        'url': registeredSubtitleUrl,
        'label': subtitle.label,
        'language': subtitle.language,
      });"""
assert s.count(old) == 1, s.count(old)
p.write_text(s.replace(old, new), encoding='utf-8')
print('patched item1')
