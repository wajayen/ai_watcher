package core

import "testing"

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
