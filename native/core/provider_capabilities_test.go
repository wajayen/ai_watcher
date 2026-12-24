package core

import "testing"

func TestSourceCapabilitiesConsistent(t *testing.T) {
	capabilities := nativeSourceCapabilitiesMap()
	if _, err := validateNativeProviderRegistry(nativeSourceRegistryStatus, nativeProviderAdapters); err != nil {
		t.Fatal(err)
	}
	for id, stage := range nativeSourceRegistryStatus {
		if stage == "active" {
			if _, found := nativeProviderAdapters[id]; !found {
				t.Fatalf("active source missing adapter: %s", id)
			}
		}
	}
	search := nativeSourceSearchCapabilities()
	categories := nativeSourceCategoryCapabilities()
	for source, adapter := range nativeProviderAdapters {
		value, exists := capabilities[source]
		if exists != nativeSourceAvailable(source) {
			t.Fatalf("availability mismatch: %s", source)
		}
		if !exists {
			continue
		}
		if value.Search != search[source] || value.Categories != categories[source] {
			t.Fatalf("legacy capability mismatch: %s", source)
		}
		if value.Downloads != (adapter.playback != nil && !adapter.disableDownloads) || value.Casting != (adapter.playback != nil && !adapter.disableCasting) {
			t.Fatalf("media capability mismatch: %s", source)
		}
		if (source == sourceDramasQ || source == sourceChinaQ) && value.CatalogPaged {
			t.Fatalf("single-page catalog declared paged: %s", source)
		}
	}
}
