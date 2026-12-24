s = open('native/core/provider_hongguo_bytevc2_test.go', encoding='utf-8').read()
old = '\tdecoded, decErr := decodeHongguoPlaybackResponse(hongguoDjapiBvc2Body)'
assert s.count(old) == 1
s = s.replace(old, '\tfetchedBody, fetchErr := d.fetchProviderText(context.Background(), hongguoPlaybackAPI+"?id=test", "https://novel.snssdk.com/")\n\tt.Logf("fetched=%q fetchErr=%v", fetchedBody, fetchErr)\n\tdecoded, decErr := decodeHongguoPlaybackResponse(hongguoDjapiBvc2Body)')
open('native/core/provider_hongguo_bytevc2_test.go', 'w', encoding='utf-8', newline='\n').write(s)
print('ok')
