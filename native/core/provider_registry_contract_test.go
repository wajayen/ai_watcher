package core

import "testing"

func TestProviderRegistryRejectsMissingRetiredAndIncompleteAdapters(t *testing.T) {
	adapter := newHongguoProviderAdapter()
	adapter.source = sourceHongguo
	if err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{}); err == nil {
		t.Fatal("missing active adapter accepted")
	}
	if err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "retired"}, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err == nil {
		t.Fatal("retired adapter accepted")
	}
	adapter.playback = nil
	if err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err == nil {
		t.Fatal("missing playback accepted")
	}
	adapter = newHongguoProviderAdapter()
	adapter.source, adapter.pagedSearch, adapter.search = sourceHongguo, true, nil
	if err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err == nil {
		t.Fatal("paged search without search accepted")
	}
}
