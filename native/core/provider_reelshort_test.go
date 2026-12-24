package core

import "testing"

func TestParseReelShortCatalog(t *testing.T) {
	body := `<a href="/episodes/episode-3-the-dragon-king-abc1234567?play_time=1"><img src="https://cdn.reelshort.com/x.jpg" alt="合成漢化短劇"></a>` +
		`<a href="/episodes/episode-3-the-dragon-king-abc1234567?play_time=1"><img src="https://cdn.reelshort.com/y.jpg" alt="重複"></a>`
	items := parseReelShortCatalog(body, "https://www.reelshort.com/")
	if len(items) != 1 {
		t.Fatalf("want 1 item, got %d", len(items))
	}
	if items[0].SourceID != "the-dragon-king~abc1234567" || items[0].DisplayTitle() != "合成漢化短劇" {
		t.Fatalf("unexpected item %+v", items[0])
	}
	if items[0].Cover != "https://cdn.reelshort.com/x.jpg" {
		t.Fatalf("cover mismatch: %s", items[0].Cover)
	}
}

func TestSplitReelShortDramaID(t *testing.T) {
	slug, chapter, ok := splitReelShortDramaID("the-dragon-king~abc1234567")
	if !ok || slug != "the-dragon-king" || chapter != "abc1234567" {
		t.Fatalf("split failed: %q %q %v", slug, chapter, ok)
	}
	if _, _, ok := splitReelShortDramaID("bad-id"); ok {
		t.Fatal("invalid id accepted")
	}
}
