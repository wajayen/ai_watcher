package core

import (
	"os"
	"testing"
)

func mustTempDir(t *testing.T) string {
	dir, err := os.MkdirTemp("", "aiwatcher_live")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = os.RemoveAll(dir) })
	return dir
}
