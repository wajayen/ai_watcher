package core

import (
	"fmt"
	"sort"
)

// validateNativeProviderRegistry 在核心仍保有完整解析器時，會自動把登錄階段補成 experimental
// 並回傳被修復的站源，避免整個輟五無法啟動。
func validateNativeProviderRegistry(registry map[string]string, adapters map[string]nativeProviderAdapter) ([]string, error) {
	repair := []string{}
	for id, stage := range registry {
		if stage != "active" {
			continue
		}
		adapter, found := adapters[id]
		if !found || adapter.source != id || adapter.catalog == nil || adapter.detail == nil || adapter.playback == nil {
			return nil, fmt.Errorf("站源 %s 的核心功能不完整，請使用完整安裝套件", id)
		}
	}
	for id, adapter := range adapters {
		stage := registry[id]
		if stage != "active" && stage != "experimental" {
			if adapter.source != id || adapter.catalog == nil || adapter.detail == nil || adapter.playback == nil {
				return nil, fmt.Errorf("站源 %s 的核心與登錄不一致", id)
			}
			registry[id] = "experimental"
			repair = append(repair, id)
			continue
		}
		if adapter.source != id || adapter.pagedSearch && adapter.search == nil || adapter.searchSuggestions && adapter.search == nil {
			return nil, fmt.Errorf("站源 %s 的功能宣告與解析器不一致", id)
		}
	}
	sort.Strings(repair)
	return repair, nil
}
