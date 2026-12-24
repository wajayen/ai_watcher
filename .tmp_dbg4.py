s = open('native/core/provider_hongguo_bytevc2_test.go', encoding='utf-8').read()
old = '\tbody := "ftypisom bvc2 plain avc1 payload"\n\tif strings.HasSuffix(req.URL.Path, "/ep1.mp4") {\n\t\tbody = "ftypbvc2 encrypted vvc payload bytes"\n\t}'
assert s.count(old) == 1
new = '\tif strings.Contains(req.URL.Path, "/api/hongguo/play") {\n\t\tbody = hongguoDjapiBvc2Body\n\t} else if strings.HasSuffix(req.URL.Path, "/ep1.mp4") {\n\t\tbody = "ftypbvc2 encrypted vvc payload bytes"\n\t} else {\n\t\tbody = "ftypisom bvc2 plain avc1 payload"\n\t}'
s = s.replace(old, 'var body string\n\t' + new)
# remove debug lines
s = s.replace('\tfetchedBody, fetchErr := d.fetchProviderText(context.Background(), hongguoPlaybackAPI+"?id=test", "https://novel.snssdk.com/")\n\tt.Logf("fetched=%q fetchErr=%v", fetchedBody, fetchErr)\n\t', '')
s = s.replace('\tdecoded, decErr := decodeHongguoPlaybackResponse(hongguoDjapiBvc2Body)\n\tt.Logf("decoded=%q decErr=%v", decoded, decErr)\n\t', '')
s = s.replace(' | body=%s", err, hongguoDjapiBvc2Body)', ')')
open('native/core/provider_hongguo_bytevc2_test.go', 'w', encoding='utf-8', newline='\n').write(s)
print('ok')
