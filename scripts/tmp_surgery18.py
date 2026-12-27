import pathlib, re

root = pathlib.Path(r"C:\ai\code\ai_watcher")
dv = root / "native" / "core" / "provider_direct_video.go"
pm = root / "native" / "core" / "provider_media.go"
ne = root / "native" / "core" / "network_edge_unlock.go"
fx = root / "native" / "core" / "provider_fixtures_test.go"

def drop_lines(text, lines):
    for ln in lines:
        assert ln in text, ln[:60]
        text = text.replace(ln + "\n", "", 1)
    return text

def drop_func(text, name):
    pat = re.compile(r"(?m)\nfunc " + re.escape(name) + r"\(.*?\n\}\n")
    m = pat.search(text)
    assert m, name
    return text[:m.start()] + text[m.end():]

def drop_block(text, block):
    assert block in text, block[:80]
    return text.replace(block, "", 1)

t = dv.read_text(encoding="utf-8")
t = drop_lines(t, [
 '\tsourceHohoj = "hohoj"\n', '\tsourceJavninja = "javninja"\n', '\tsourceNjavtv = "njavtv"\n',
 '\tsourceSupjav = "supjav"\n', '\tsourceJavfilms = "javfilms"\n', '\tsourceGoodav17 = "goodav17"\n',
 '\tsourceGetav = "getav"\n', '\tsourceGgjave = "ggjav"\n', '\tsourceBestjavporn = "bestjavporn"\n',
 '\tsourceJavdock = "javdock"\n', '\tsourceNjav = "njav"\n', '\tsourceThanju = "thanju"\n',
 '\tsourceAv01 = "av01"\n', '\tsourceTktube = "tktube"\n', '\tsourceYfsp = "yfsp"\n',
 '\tsourceIkanbot = "ikanbot"\n',
 '\tbaseHohoj = "https://hohoj.tv"\n', '\tbaseJavninja = "https://jav.ninja"\n', '\tbaseNjavtv = "https://njavtv.com"\n',
 '\tbaseSupjav = "https://supjav.com"\n', '\tbaseJavfilms = "https://javfilms.com"\n', '\tbaseGoodav17 = "https://goodav17.com"\n',
 '\tbaseGetav = "https://getav.net"\n', '\tbaseGgjave = "https://ggjav.com"\n', '\tbaseBestjavporn = "https://www.bestjavporn.com"\n',
 '\tbaseJavdock = "https://www.javdock.com"\n', '\tbaseNjav = "https://www.njav.com"\n', '\tbaseThanju = "https://www.thanju.com"\n',
 '\tbaseAv01 = "https://www.av01.media"\n', '\tbaseTktube = "https://tktube.com"\n', '\tbaseYfsp = "https://www.yfsp.tv"\n',
 '\tbaseIkanbot = "https://www1.ikanbot.com"\n',
 'var re3korPayload = regexp.MustCompile(`(?i)data-payload="([A-Za-z0-9+/=]{48,})"`)\n',
 'var reGGJavMirrorURL = regexp.MustCompile(`(?i)https?://video-[a-z0-9.-]+\\.ggjav\\.com/[^"\'<>\\s\\\\]+?\\.m3u8(?:\\?[^"\'<>\\s\\\\]*)?`)\n',
 'var reEmbedUParam = regexp.MustCompile(`(?i)[?&]u=([A-Za-z0-9+/=_%-]+)`)\n',
 'var reGGJavBlobVar = regexp.MustCompile(`var\\s+l\\s*=\\s*\'([A-Za-z0-9+/=]+)\'`)\n',
 'var reSurritM3U8 = regexp.MustCompile(`(?i)(?:https:)?//(?:c\\.|d\\.)?surrit\\.com/[^"\'\\s<>\\\\]+?\\.m3u8(?:\\?[^"\'\\s<>\\\\]*)?`)\n',
 'var reSupjavVideoBG = regexp.MustCompile(`id="dz_video"[^>]*bg="([^"]+)"`)\n',
 'var reSupjavServerLink = regexp.MustCompile(`class="btn-server"[^>]*data-link="([^"]+)"`)\n',
 'var reSupjavPageToken = regexp.MustCompile(`\\?c=([A-Za-z0-9+/=_%.-]+)`)\n',
 'var reGetavStorageBase = regexp.MustCompile(`storage_base\\s*[:=]\\s*[\'"]([^\'"]+)[\'"]`)\n',
 'var reGeojTokenV2 = regexp.MustCompile(`token_v2\\s*[:=]\\s*[\'"]([^\'"]+)[\'"]`)\n',
 'var reGeojExpires = regexp.MustCompile(`expires\\s*[:=]\\s*[\'"]?(\\d+)[\'"]?`)\n',
 'var reAv01Access = regexp.MustCompile(`access_token\\s*[:=]\\s*[\'"]([^\'"]+)[\'"]`)\n',
 'var reNjavVideoID = regexp.MustCompile(`Video\\(\\{id:\\s*[\'"]?(\\d+)`)\n',
 'var reNjavDataID = regexp.MustCompile(`data-id="(\\d+)"`)\n',
 'var reNjavPlayerM3U8 = regexp.MustCompile(`(?i)(?:https:)?//[^"\'\\s<>\\\\]+?\\.m3u8(?:\\?[^"\'\\s<>\\\\]*)?`)\n',
 'var reNjavPlayerFile = regexp.MustCompile(`(?i)(?:https:)?//[^"\'\\s<>\\\\]+?\\.mp4(?:\\?[^"\'\\s<>\\\\]*)?`)\n',
 'var reThanjuPlayLink = regexp.MustCompile(`(?i)href="(/play/\\d+/\\d+-1\\.html[^"]*)"`)\n',
 'var reThanjuEncrypt = regexp.MustCompile(`encrypt=(\\d)`)\n',
 'var re3korPlayID = regexp.MustCompile(`bb_a\\(\'([A-Za-z0-9_-]+)\'`)\n',
 'var reBestjavConfig = regexp.MustCompile(`data-config="([A-Za-z0-9+/=]+)"`)\n',
 'var reTktubeFile = regexp.MustCompile(`(?i)/get_file/[A-Za-z0-9_-]+/([A-Za-z0-9_-]+)_(\\d{3,4})p\\.mp4`)\n',
 'var reIkanbotCurrentID = regexp.MustCompile(`current_id\\s*[:=]\\s*[\'"]?(\\d+)`)\n',
 'var reIkanbotMtype = regexp.MustCompile(`mtype\\s*[:=]\\s*[\'"]?(\\w+)[\'"]?`)\n',
 'var reIkanbotToken = regexp.MustCompile(`e_token\\s*[:=]\\s*[\'"]([^\'"]+)[\'"]`)\n',
])
for fn in ["hohojPlayback","ggjavPlayback","goodav17Playback","supjavPlayback","getavPlayback",
           "bestjavPlayback","javdockPlayback","njavPlayback","thanjuPlayback","korPlayback",
           "av01Playback","tktubePlayback","tktubeQualityRank","ikanbotPlayback","rc4KeyDecode","rc4DoubleDecode"]:
    t = drop_func(t, fn)
dv.write_text(t, encoding="utf-8")

t = pm.read_text(encoding="utf-8")
t = drop_block(t, '\tcase sourceSupjav:\n\t\tfallback = baseSupjav\n\tcase sourceHayav:\n\t\tfallback = baseHayav\n\tcase sourceJavdock:\n\t\tfallback = baseJavdock\n\tcase sourceTktube:\n\t\tfallback = baseTktube\n')
t = drop_block(t, '\tcase sourceHayav:\n\t\tfallback = baseHayav\n')
t = t.replace('\tcase sourceHayav:\n\t\tfallback = baseHayav\n', '', 1)
t = drop_block(t, '\tcase host == "njavtv.com" || strings.HasSuffix(host, ".njavtv.com"):\n\t\treturn sourceNjavtv\n\tcase host == "goodav17.com" || strings.HasSuffix(host, ".goodav17.com") || strings.HasPrefix(host, "video-") && strings.HasSuffix(host, ".ggjav.com"):\n\t\treturn sourceGoodav17\n')
t = drop_block(t, '\tcase host == "www.javdock.com" || strings.HasSuffix(host, ".javdock.com"):\n\t\treturn sourceJavdock\n\tcase host == "www.av01.media" || strings.HasSuffix(host, ".av01.media") || host == "cdn.av01.tv" || host == "files.iw01.xyz":\n\t\treturn sourceAv01\n')
t = t.replace('\t"goodav17.com",\n', '', 1).replace('\t"www1.ikanbot.com",\n', '', 1)
pm.write_text(t, encoding="utf-8")

t = ne.read_text(encoding="utf-8")
t = t.replace('\t"goodav17.com",\n', '', 1).replace('\t"www1.ikanbot.com",\n', '', 1)
ne.write_text(t, encoding="utf-8")

t = fx.read_text(encoding="utf-8")
t = t.replace('return jableSite.parseCatalog(f.Catalog)\tcase sourceHohoj:', 'return jableSite.parseCatalog(f.Catalog)\n\tcase sourceHohoj:', 1)
t = t.replace('return SiteThanju.parseCatalog(f.Catalog)\tcase sourceAv01:', 'return SiteThanju.parseCatalog(f.Catalog)\n\tcase sourceAv01:', 1)
blocks = [
 '\tcase sourceHohoj:\n\t\treturn SiteHohoj.parseCatalog(f.Catalog)\n',
 '\tcase sourceJavninja:\n\t\treturn SiteJavninja.parseCatalog(f.Catalog)\n',
 '\tcase sourceNjavtv:\n\t\treturn SiteNjavtv.parseCatalog(f.Catalog)\n',
 '\tcase sourceSupjav:\n\t\treturn SiteSupjav.parseCatalog(f.Catalog)\n',
 '\tcase sourceJavfilms:\n\t\treturn SiteJavfilms.parseCatalog(f.Catalog)\n',
 '\tcase sourceGoodav17:\n\t\treturn SiteGoodav17.parseCatalog(f.Catalog)\n',
 '\tcase sourceGetav:\n\t\treturn SiteGetav.parseCatalog(f.Catalog)\n',
 '\tcase sourceGgjave:\n\t\treturn SiteGgjave.parseCatalog(f.Catalog)\n',
 '\tcase sourceBestjavporn:\n\t\treturn SiteBestjavporn.parseCatalog(f.Catalog)\n',
 '\tcase sourceJavdock:\n\t\treturn SiteJavdock.parseCatalog(f.Catalog)\n',
 '\tcase sourceNjav:\n\t\treturn SiteNjav.parseCatalog(f.Catalog)\n',
 '\tcase sourceThanju:\n\t\treturn SiteThanju.parseCatalog(f.Catalog)\n',
 '\tcase sourceAv01:\n\t\treturn SiteAv01.parseCatalog(f.Catalog)\n',
 '\tcase sourceTktube:\n\t\treturn SiteTktube.parseCatalog(f.Catalog)\n',
 '\tcase sourceYfsp:\n\t\treturn SiteYfsp.parseCatalog(f.Catalog)\n',
 '\tcase sourceIkanbot:\n\t\treturn SiteIkanbot.parseCatalog(f.Catalog)\n',
]
for b in blocks:
    assert b in t, b[:60]
    t = t.replace(b, '', 1)
fx.write_text(t, encoding="utf-8")
print("surgery done")
