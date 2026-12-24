s = open('native/core/provider_hongguo_bytevc2_test.go', encoding='utf-8').read()
old = '\tmedia, err := d.resolveHongguoPlaybackAPI(context.Background(), "123456", "654321")'
assert s.count(old) == 1
s = s.replace(old, '\tdecoded, decErr := decodeHongguoPlaybackResponse(hongguoDjapiBvc2Body)\n\tt.Logf("decoded=%q decErr=%v", decoded, decErr)\n\tmedia, err := d.resolveHongguoPlaybackAPI(context.Background(), "123456", "654321")')
open('native/core/provider_hongguo_bytevc2_test.go', 'w', encoding='utf-8', newline='\n').write(s)
print('ok')
