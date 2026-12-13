package core

import (
	"encoding/json"
	"os"
	"path/filepath"
	"strconv"
	"testing"
)

func FuzzProviderCatalogs(f *testing.F) {
	for _, seed := range []string{"", "<a href=", "{\"data\":[null,{},1]}", "<script>blocked</script>", "\x00\xff"} {
		f.Add(seed)
	}
	paths, err := filepath.Glob("testdata/providers/v1/*.json")
	if err != nil {
		f.Fatal(err)
	}
	for _, path := range paths {
		body, err := os.ReadFile(path)
		if err != nil {
			f.Fatal(err)
		}
		var fixture versionedProviderFixture
		if err = json.Unmarshal(body, &fixture); err != nil {
			f.Fatal(err)
		}
		f.Add(fixture.Catalog)
	}
	f.Fuzz(func(t *testing.T, body string) {
		if len(body) > 128*1024 {
			t.Skip()
		}
		base := "https://fixture.invalid/"
		parsers := []func() []Drama{
			func() []Drama { return parseHuangguoVideoCards(body, base) },
			func() []Drama { return parseGimyaiCards(body, base) },
			func() []Drama { return parseMvffmCards(body, base) },
			func() []Drama { return parseDramaqCards(body, base) },
			func() []Drama { return parseGimyAnimeCatalog(body) },
			func() []Drama { return parseSeriesQCatalog(sourceDramasQ, body, "https://dramasq.io/") },
			func() []Drama { return parseSeriesQCatalog(sourceChinaQ, body, "https://chinaq.fun/") },
			func() []Drama { return parseHuangguoAIJSONCards([]byte(body), base, "") },
			func() []Drama { return avbebeSite.parseCatalog(body) },
			func() []Drama { return jav18Site.parseCatalog(body) },
			func() []Drama { return tinyAVideoSite.parseCatalog(body) },
			func() []Drama { return avJoySite.parseCatalog(body) },
			func() []Drama { return xiaoyaCatalogSite.parseCatalog(body) },
		}
		for _, parse := range parsers {
			rows := parse()
			if len(rows) > len(body)+1 {
				t.Fatal("unbounded parser output")
			}
			for _, row := range rows {
				if row.ID == "" || row.Source == "" {
					t.Fatal("invalid catalog identity")
				}
			}
		}
	})
}

func FuzzDownloadContentRange(f *testing.F) {
	for _, seed := range []string{"bytes 0-9/10", "bytes 0-9/10 trailing", "bytes -1-9/10", "bytes 0-10/10", "bytes 9223372036854775808-0/1", "", "bytes 0-0/1\n"} {
		f.Add(seed)
	}
	f.Fuzz(func(t *testing.T, value string) {
		if len(value) > 4096 {
			t.Skip()
		}
		start, end, total, ok := nativeDownloadRange(value)
		if ok {
			expected := "bytes " + strconv.FormatInt(start, 10) + "-" + strconv.FormatInt(end, 10) + "/" + strconv.FormatInt(total, 10)
			if start < 0 || end < start || total <= end {
				t.Fatal("invalid range accepted")
			}
			a, b, c, valid := nativeDownloadRange(expected)
			if !valid || a != start || b != end || c != total {
				t.Fatal("range does not round trip")
			}
		}
		a, b, c, valid := nativeContentRange(value)
		if valid != ok || a != start || b != end || c != total {
			t.Fatal("range parsers disagree")
		}
	})
}
func TestDownloadContentRangeRejectsTrailingGarbage(t *testing.T) {
	for _, value := range []string{"bytes 0-9/10 trailing", "bytes 0-9/10\n", "bytes +0-9/10", "bytes 0-9/10/20"} {
		if _, _, _, ok := nativeDownloadRange(value); ok {
			t.Fatal("malformed range accepted", value)
		}
	}
}
