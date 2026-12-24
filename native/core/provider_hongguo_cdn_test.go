package core

import "testing"

func TestHongguoCDNFamilyAlternates(t *testing.T) {
	if got := hongguoCDNFamilyAlternates("https://api5-normal-sinfonlinea.fqnovel.com/x.mp4"); len(got) != 1 || got[0] != "api5-normal-sinfonlineb.fqnovel.com" {
		t.Fatalf("sinfonlinea alternate wrong: %v", got)
	}
	if got := hongguoCDNFamilyAlternates("https://api5-normal-sinfonlineb.fqnovel.com/x.mp4"); len(got) != 1 || got[0] != "api5-normal-sinfonlinea.fqnovel.com" {
		t.Fatalf("sinfonlineb alternate wrong: %v", got)
	}
	got := hongguoCDNFamilyAlternates("https://v11-reading-videocdn302.qznovelvod.com/x.mp4")
	if len(got) != 3 {
		t.Fatalf("expected 3 version-prefix alternates, got %d: %v", len(got), got)
	}
	for _, alt := range got {
		if alt != "v18-reading-videocdn302.qznovelvod.com" && alt != "v26-reading-videocdn302.qznovelvod.com" && alt != "v31-reading-videocdn302.qznovelvod.com" {
			t.Fatalf("unexpected alternate %q", alt)
		}
	}
	if got := hongguoCDNFamilyAlternates("https://other-cdn.example.com/x.mp4"); len(got) != 0 {
		t.Fatalf("unknown family should yield no alternates: %v", got)
	}
}
