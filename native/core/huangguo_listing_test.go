package core

import "testing"

func TestHuangguoDetailHrefAcceptsVideoPath(t *testing.T) {
	for _, tc := range []struct{ html, want string }{
		{`<a class="hg-drama-card__cover-link" href="/video/21053/">x</a>`, "21053"},
		{`<a href="/detail/7/">y</a>`, "7"},
	} {
		m := reDetailHref.FindStringSubmatch(tc.html)
		if len(m) < 3 || m[2] != tc.want {
			t.Fatalf("%q -> %v", tc.html, m)
		}
	}
	if got := detailIDFromString("/video/21053/"); got != "21053" {
		t.Fatalf("detailIDFromString video path got %q", got)
	}
	if got := detailIDFromString("/detail/7/"); got != "7" {
		t.Fatalf("detailIDFromString detail path got %q", got)
	}
}

func TestHuangguoTitleNearDetailVideoPath(t *testing.T) {
	raw := `<div class="hg-drama-card"><a href="/video/21053/"></a><span class="hg-drama-card__title">精神小妹的飯票</span></div>`
	if got := titleNearDetail(raw, "21053"); got != "精神小妹的飯票" {
		t.Fatalf("titleNearDetail video path got %q", got)
	}
	if got := titleNearDetail(raw, "9999"); got != "" {
		t.Fatalf("titleNearDetail mismatched id got %q", got)
	}
}
