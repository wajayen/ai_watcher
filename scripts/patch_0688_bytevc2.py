import pathlib, sys

def patch(path, old, new):
    p = pathlib.Path(path)
    text = p.read_bytes().decode('utf-8')
    nl = '\r\n' if '\r\n' in text else '\n'
    o = old.replace('\n', nl)
    n = new.replace('\n', nl)
    if text.count(o) != 1:
        print(f'FAIL {path}: anchor count {text.count(o)}')
        sys.exit(1)
    p.write_bytes(text.replace(o, n, 1).encode('utf-8'))
    print(f'OK {path}')

patch('native/core/provider_hongguo_bytevc2.go',
'\t"context"\n',
'\t"context"\n\t"crypto/aes"\n')

patch('native/core/provider_hongguo_bytevc2.go',
'	if len(selected.Variants) == 0 {\n\t\treturn false, nil\n\t}\n',
'	if len(selected.Variants) == 0 {\n\t\treturn false, nil\n\t}\n\tif len(selected.CENCKey) == aes.BlockSize {\n\t\t// ByteVC2 容器已帶 16 位元組 ContentKey：改由播放層 decryption_key 解密，保留 1080p 原畫。\n\t\treturn false, nil\n\t}\n')

patch('native/core/provider_hongguo_native_media.go',
'\t\tcodec := strings.ToLower(mapString(meta, "codec_type"))\n\t\tif codec == "bytevc2" || strings.Contains(strings.ToLower(mapString(variant, "gear_des_key")), "bytevc2") {\n\t\t\tcontinue\n\t\t}\n',
'\t\tcodec := strings.ToLower(mapString(meta, "codec_type"))\n\t\t// bytevc2 不再整組排除：有 spade_a 時帶 16 位元組 ContentKey 走 decryption_key 解密保留高畫質，\n\t\t// 無金鑰時由 preferHongguoPlainVariant 降畫質回明文線路。\n')

patch('native/core/provider_hongguo_v5.go',
'// level 3/4 只回 bytevc2-only 模型，所有消費者會排除。',
'// level 3/4 只回 bytevc2-only 模型，0.6.88 起由 decryption_key 解密保留高畫質。')

patch('native/core/provider_hongguo_bytevc2_test.go',
'\tif media.URL != "https://cdn.hongguo-test.test/ep2.mp4" {\n\t\tt.Fatalf("expected plain fallback variant, got %q", media.URL)\n\t}\n\tif media.Quality != 720 {\n\t\tt.Fatalf("expected fallback quality 720, got %d", media.Quality)\n\t}\n}',
'\tif media.URL != "https://cdn.hongguo-test.test/ep1.mp4" {\n\t\tt.Fatalf("expected bytevc2 1080p variant retained via decryption key, got %q", media.URL)\n\t}\n\tif media.Quality != 1080 {\n\t\tt.Fatalf("expected retained quality 1080, got %d", media.Quality)\n\t}\n\tif len(media.CENCKey) != 16 {\n\t\tt.Fatalf("expected 16-byte decryption key, got %d bytes", len(media.CENCKey))\n\t}\n}\n\nfunc TestHongguoSelectAppMediaByteVC2KeepsHighQuality(t *testing.T) {\n\tmodel := map[string]any{\n\t\t"video_duration": 240,\n\t\t"video_list": []any{\n\t\t\tmap[string]any{\n\t\t\t\t"video_meta":   map[string]any{"codec_type": "bytevc2", "definition": "1080", "vheight": "1080"},\n\t\t\t\t"encrypt_info": map[string]any{"spade_a": hongguoByteVC2TestSpade},\n\t\t\t\t"main_url":     []any{"https://cdn.hongguo-test.test/ep1.mp4"},\n\t\t\t},\n\t\t\tmap[string]any{\n\t\t\t\t"video_meta": map[string]any{"codec_type": "h264", "definition": "720", "vheight": "720"},\n\t\t\t\t"main_url":   []any{"https://cdn.hongguo-test.test/ep2.mp4"},\n\t\t\t},\n\t\t},\n\t}\n\tmedia, err := selectHongguoAppMedia(model)\n\tif err != nil {\n\t\tt.Fatalf("selectHongguoAppMedia failed: %v", err)\n\t}\n\tif media.URL != "https://cdn.hongguo-test.test/ep1.mp4" || media.Quality != 1080 || len(media.CENCKey) != 16 {\n\t\tt.Fatalf("expected bytevc2 1080p with decryption key, got url=%q quality=%d key=%d bytes", media.URL, media.Quality, len(media.CENCKey))\n\t}\n}\n\nconst hongguoByteVC2TestSpade = "kbQT81q6EfZfuxDraZIS7mySK9phkC3dYpMywki4NMVLuTrhYLs85mO4A9rLy+TNig=="')
