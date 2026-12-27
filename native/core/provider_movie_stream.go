package core

import (
	"fmt"
	"strings"
)

// isMovieCategory 判斷站源分類是否為電影類（電影、動作片、劇情片…）。
func isMovieCategory(name string) bool {
	name = strings.TrimSpace(name)
	if name == "" {
		return false
	}
	if strings.Contains(name, "電影") {
		return true
	}
	return strings.HasSuffix(name, "片") && len([]rune(name)) <= 6
}

// movieStreamTitle 把同一部電影的多條播放線路標成「分流N」，
// 有線路或畫質名稱時附加其後（例：分流2 · 720P）。
func movieStreamTitle(index int, extra string) string {
	extra = strings.TrimSpace(extra)
	if extra == "" {
		return fmt.Sprintf("分流%d", index)
	}
	return fmt.Sprintf("分流%d · %s", index, extra)
}
