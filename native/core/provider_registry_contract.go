package core

import "fmt"

func validateNativeProviderRegistry(registry map[string]string, adapters map[string]nativeProviderAdapter) error {
	for id, stage := range registry {
		if stage != "active" {
			continue
		}
		adapter, found := adapters[id]
		if !found || adapter.source != id || adapter.catalog == nil || adapter.detail == nil || adapter.playback == nil {
			return fmt.Errorf("站源 %s 的核心功能不完整，請使用完整安裝套件", id)
		}
	}
	for id, adapter := range adapters {
		stage := registry[id]
		if stage != "active" && stage != "experimental" {
			return fmt.Errorf("站源 %s 的核心與登錄不一致", id)
		}
		if adapter.source != id || adapter.pagedSearch && adapter.search == nil || adapter.searchSuggestions && adapter.search == nil {
			return fmt.Errorf("站源 %s 的功能宣告與解析器不一致", id)
		}
	}
	return nil
}
