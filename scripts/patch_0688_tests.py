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

patch('native/core/app_playback_routes_test.go',
'\t\t"https://media.test/main.mp4?token=a%2Fb", "https://backup.test/main.mp4?token=unchanged",\n\t\t"https://third.test/main.mp4", "https://media.test/hevc.mp4", "https://media.test/low.mp4",\n\t}\n\tif !reflect.DeepEqual(addresses, want) || !reflect.DeepEqual(choices.qualities, []int{1080, 720}) {',
'\t\t"https://media.test/unsupported.mp4", "https://backup.test/unsupported.mp4",\n\t\t"https://media.test/main.mp4?token=a%2Fb", "https://backup.test/main.mp4?token=unchanged",\n\t\t"https://third.test/main.mp4", "https://media.test/hevc.mp4", "https://media.test/low.mp4",\n\t}\n\tif !reflect.DeepEqual(addresses, want) || !reflect.DeepEqual(choices.qualities, []int{2160, 1080, 720}) {')

patch('native/core/app_test.go',
'\t\tmap[string]any{"main_url": "https://media.example.test/new.mp4", "video_meta": map[string]any{"codec_type": "bytevc2", "definition": "2160p"}},',
'\t\tmap[string]any{"main_url": "https://media.example.test/new.mp4", "video_meta": map[string]any{"codec_type": "bytevc2", "definition": "2160p"}, "encrypt_info": map[string]any{"spade_a": hongguoByteVC2TestSpade}},')

patch('native/core/app_test.go',
'\tif err != nil || media.Quality != 1080 || !strings.HasSuffix(media.URL, "high.mp4") {\n\t\tt.Fatalf("wrong playable quality: %v", err)\n\t}',
'\tif err != nil || media.Quality != 2160 || !strings.HasSuffix(media.URL, "new.mp4") || len(media.CENCKey) != 16 {\n\t\tt.Fatalf("wrong playable quality: %v", err)\n\t}')
