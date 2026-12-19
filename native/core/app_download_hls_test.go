package core

import (
	"context"
	"strings"
	"testing"
)

func TestHLSAttributesNormalizesCase(t *testing.T) {
	attrs := nativeHLSAttributes(`#EXT-X-STREAM-INF:bandwidth=1200000,resolution=1280x720,uri="stream.m3u8"`)
	if attrs["BANDWIDTH"] != "1200000" {
		t.Fatalf("expected normalized BANDWIDTH, got %q", attrs["BANDWIDTH"])
	}
	if attrs["RESOLUTION"] != "1280x720" {
		t.Fatalf("expected normalized RESOLUTION, got %q", attrs["RESOLUTION"])
	}
	if attrs["URI"] != "stream.m3u8" {
		t.Fatalf("expected normalized URI, got %q", attrs["URI"])
	}
}

func TestHLSHasEndListRequiresExactDirectiveLine(t *testing.T) {
	liveLike := []string{
		"#EXTM3U",
		"#EXTINF:6.0,",
		"https://cdn.example/seg1.ts?note=#EXT-X-ENDLIST",
	}
	if nativeHLSHasEndList(liveLike) {
		t.Fatal("expected URL query containing #EXT-X-ENDLIST not to satisfy endlist check")
	}
	vod := []string{
		"#EXTM3U",
		"#EXTINF:6.0,",
		"https://cdn.example/seg1.ts",
		"  #EXT-X-ENDLIST  ",
	}
	if !nativeHLSHasEndList(vod) {
		t.Fatal("expected exact #EXT-X-ENDLIST line to be detected")
	}
}

func TestDownloadBundleRewritesMixedCaseURIAttributes(t *testing.T) {
	manager := &nativeDownloads{}
	const address = "https://media.example.test/catalog/index.m3u8"
	const input = `#EXTM3U
#EXT-X-MAP:uri="init.mp4",BYTERANGE="128@0"
#EXT-X-KEY:METHOD=AES-128,uRi="enc.key"
#EXTINF:3.0,
clip.m4s
#EXT-X-ENDLIST
`
	key := []byte("0123456789abcdef")
	bundle, err := manager.downloadBundle(context.Background(), providerMedia{URL: address, Playlist: input, HLSKey: key}, 0)
	if err != nil {
		t.Fatal(err)
	}
	if len(bundle.assets) != 3 {
		t.Fatalf("expected map, key and segment, got %d assets", len(bundle.assets))
	}
	output := string(bundle.playlists["index.m3u8"])
	for _, asset := range bundle.assets {
		if !strings.Contains(output, asset.name) || strings.Contains(output, asset.address) {
			t.Fatalf("playlist did not use local asset %q: %s", asset.name, output)
		}
		if asset.key && string(asset.data) != string(key) {
			t.Fatalf("wrong synthetic key bytes")
		}
	}
	if strings.Count(output, `URI="`) != 2 || strings.Contains(output, `uri="`) || strings.Contains(output, `uRi="`) ||
		!strings.Contains(output, `BYTERANGE="128@0"`) {
		t.Fatalf("unresolved or malformed HLS attributes: %s", output)
	}
}

func TestHLSURIRewriteRejectsAmbiguousOrUnquotedReferences(t *testing.T) {
	for _, value := range []string{`URI="a",uri="b"`, `uri=unquoted`, `URI=""`} {
		t.Run(value, func(t *testing.T) {
			_, err := nativeHLSRewriteURI("#EXT-X-MAP:"+value, func(string) (string, error) {
				t.Fatal("invalid attribute was used to load a resource")
				return "", nil
			})
			if err == nil {
				t.Fatal("invalid URI attribute was accepted")
			}
		})
	}
}
