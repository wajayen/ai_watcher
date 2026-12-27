import pathlib
p = pathlib.Path(r"C:\ai\code\ai_watcher\scripts\tmp_surgery18.py")
t = p.read_text(encoding="utf-8")
for name in ["re3korPayload","reGGJavMirrorURL","reEmbedUParam","reGGJavBlobVar","reSurritM3U8","reSupjavVideoBG","reSupjavServerLink","reSupjavPageToken","reGetavStorageBase","reGeojTokenV2","reGeojExpires","reAv01Access","reNjavVideoID","reNjavDataID","reNjavPlayerM3U8","reNjavPlayerFile","reThanjuPlayLink","reThanjuEncrypt","re3korPlayID","reBestjavConfig","reTktubeFile","reIkanbotCurrentID","reIkanbotMtype","reIkanbotToken"]:
    t = t.replace("'\\tvar " + name, "'var " + name)
p.write_text(t, encoding="utf-8")
print("ok")
