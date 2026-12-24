package core

import "testing"

func TestProviderRegistryRejectsMissingRetiredAndIncompleteAdapters(t *testing.T) {
	adapter := newHongguoProviderAdapter()
	adapter.source = sourceHongguo
	if _, err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{}); err == nil {
		t.Fatal("missing active adapter accepted")
	}
	retiredRegistry := map[string]string{sourceHongguo: "retired"}
	if repaired, err := validateNativeProviderRegistry(retiredRegistry, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err != nil || len(repaired) != 1 || retiredRegistry[sourceHongguo] != "experimental" {
		t.Fatalf("retired adapter not repaired: %v %v", repaired, err)
	}
	adapter.playback = nil
	if _, err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err == nil {
		t.Fatal("missing playback accepted")
	}
	adapter = newHongguoProviderAdapter()
	adapter.source, adapter.pagedSearch, adapter.search = sourceHongguo, true, nil
	if _, err := validateNativeProviderRegistry(map[string]string{sourceHongguo: "active"}, map[string]nativeProviderAdapter{sourceHongguo: adapter}); err == nil {
		t.Fatal("paged search without search accepted")
	}
}

func TestProviderRegistryRepairsMissingStage(t *testing.T) {
	adapter := newHongguoProviderAdapter()
	adapter.source = sourceHongguo
	registry := map[string]string{}
	repaired, err := validateNativeProviderRegistry(registry, map[string]nativeProviderAdapter{sourceHongguo: adapter})
	if err != nil || len(repaired) != 1 || repaired[0] != sourceHongguo || registry[sourceHongguo] != "experimental" {
		t.Fatalf("repair failed: %v %v", repaired, err)
	}
}
