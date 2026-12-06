package core

import "testing"

func TestPlaybackProviderAdaptersExposeResolver(t *testing.T) {
	for _, source := range []string{
		sourceHongguo,
		sourceHuangdou,
		sourceHuangguoAI,
		sourceHuangguoVideo,
		sourceHuangju,
		sourceCloudFront,
	} {
		adapter, ok := nativeProviderForSource(source)
		if !ok {
			t.Fatalf("missing provider adapter for %s", source)
		}
		if adapter.playback == nil {
			t.Fatalf("provider %s has no playback resolver", source)
		}
		if adapter.categories == nil || adapter.catalog == nil || adapter.detail == nil {
			t.Fatalf("provider %s is missing a required catalog contract", source)
		}
	}
}
