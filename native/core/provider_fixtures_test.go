package core

import (
	"context"
	"encoding/json"
	"errors"
	"net/http"
	"os"
	"path/filepath"
	"strings"
	"testing"
	"time"
)

type versionedProviderFixture struct {
	Schema        int    `json:"schema"`
	Revision      int    `json:"revision"`
	Source        string `json:"source"`
	Base          string `json:"base"`
	SourceID      string `json:"sourceId"`
	Title         string `json:"title"`
	Catalog       string `json:"catalog"`
	ExpiredStatus int    `json:"expiredStatus"`
	ExpiredBody   string `json:"expiredBody"`
	Playlist      string `json:"playlist"`
}

func fixtureCatalog(t *testing.T, f versionedProviderFixture) []Drama {
	t.Helper()
	var row map[string]any
	_ = json.Unmarshal([]byte(f.Catalog), &row)
	switch f.Source {
	case sourceHongguo:
		return []Drama{hongguoDramaFromAny(row, "")}
	case sourceHuangdou:
		return []Drama{huangdouDramaFromMap(row)}
	case sourceHuangju:
		item, err := huangjuDramaFromMap(row, f.Base, "")
		if err != nil {
			t.Fatal(err)
		}
		return []Drama{item}
	case sourceHuangguoAI:
		item, ok := dramaFromAIMap(row, f.Base, "")
		if !ok {
			t.Fatal("AI fixture was not recognized")
		}
		return []Drama{item}
	case sourceCloudFront:
		var item Drama
		if err := json.Unmarshal([]byte(f.Catalog), &item); err != nil {
			t.Fatal(err)
		}
		item.Source, item.SourceID, item.ID = f.Source, item.ID, providerDramaID(f.Source, item.ID)
		return []Drama{item}
	case sourceHuangguoVideo:
		return parseHuangguoVideoCards(f.Catalog, f.Base)
	case sourceGimyai:
		return parseGimyaiCards(f.Catalog, f.Base)
	case sourceMvffm:
		return parseMvffmCards(f.Catalog, f.Base)
	case sourceDramasQ, sourceChinaQ:
		return parseSeriesQCatalog(f.Source, f.Catalog, f.Base)
	case sourceDramaq:
		return parseDramaqCards(f.Catalog, f.Base)
	case sourceGimyAnime:
		return parseGimyAnimeCatalog(f.Catalog)
	case sourceJanime:
		var item janimeIndexEntry
		if err := json.Unmarshal([]byte(f.Catalog), &item); err != nil {
			t.Fatal(err)
		}
		return []Drama{item.toDrama()}
	case sourceAVBebe:
		return avbebeSite.parseCatalog(f.Catalog)
	case source18JAV:
		return jav18Site.parseCatalog(f.Catalog)
	case sourceTinyAVideo:
		return tinyAVideoSite.parseCatalog(f.Catalog)
	case sourceMissav:
		return missavSite.parseCatalog(f.Catalog)
	case sourceHanime1:
		return SiteHanime1.parseCatalog(f.Catalog)
	case sourceJable:
		return jableSite.parseCatalog(f.Catalog)
	case source85xvideo:
		return Site85xvideo.parseCatalog(f.Catalog)
	case sourceHohoj:
		return SiteHohoj.parseCatalog(f.Catalog)
	case sourceJavninja:
		return SiteJavninja.parseCatalog(f.Catalog)
	case sourceNjavtv:
		return SiteNjavtv.parseCatalog(f.Catalog)
	case sourceSupjav:
		return SiteSupjav.parseCatalog(f.Catalog)
	case sourceJavfilms:
		return SiteJavfilms.parseCatalog(f.Catalog)
	case sourceGoodav17:
		return SiteGoodav17.parseCatalog(f.Catalog)
	case sourceHayav:
		return SiteHayav.parseCatalog(f.Catalog)
	case sourceGetav:
		return SiteGetav.parseCatalog(f.Catalog)
	case sourceGgjave:
		return SiteGgjave.parseCatalog(f.Catalog)
	case sourceBestjavporn:
		return SiteBestjavporn.parseCatalog(f.Catalog)
	case sourceJavdock:
		return SiteJavdock.parseCatalog(f.Catalog)
	case sourceNjav:
		return SiteNjav.parseCatalog(f.Catalog)
	case sourceThanju:
		return SiteThanju.parseCatalog(f.Catalog)
	case source3kor:
		return Site3kor.parseCatalog(f.Catalog)
	case sourceAv01:
		return SiteAv01.parseCatalog(f.Catalog)
	case sourceTktube:
		return SiteTktube.parseCatalog(f.Catalog)
	case sourceYfsp:
		return SiteYfsp.parseCatalog(f.Catalog)
	case sourceIkanbot:
		return SiteIkanbot.parseCatalog(f.Catalog)
	case sourceReelShort:
		return parseReelShortCatalog(f.Catalog, f.Base)
	case sourceAVJoy:
		return avJoySite.parseCatalog(f.Catalog)
	case sourceXiaoyakankan:
		return xiaoyaCatalogSite.parseCatalog(f.Catalog)
	default:
		t.Fatal("missing fixture parser", f.Source)
		return nil
	}
}

func TestVersionedProviderFixtures(t *testing.T) {
	paths, err := filepath.Glob("testdata/providers/v1/*.json")
	if err != nil {
		t.Fatal(err)
	}
	adapters := buildNativeProviderAdapters()
	seen := map[string]bool{}
	for _, path := range paths {
		var fixture versionedProviderFixture
		body, err := os.ReadFile(path)
		if err != nil || json.Unmarshal(body, &fixture) != nil {
			t.Fatal("invalid fixture", path, err)
		}
		adapter, exists := adapters[fixture.Source]
		if !exists || seen[fixture.Source] || fixture.Schema != 1 || fixture.Revision < 1 || fixture.ExpiredStatus != 403 {
			t.Fatal("invalid fixture identity or revision", path)
		}
		seen[fixture.Source] = true
		t.Run(fixture.Source, func(t *testing.T) {
			t.Run("catalog", func(t *testing.T) {
				items := fixtureCatalog(t, fixture)
				if len(items) != 1 || items[0].SourceID != fixture.SourceID || items[0].DisplayTitle() != fixture.Title {
					t.Fatalf("catalog mismatch: %+v", items)
				}
			})
			t.Run("playback-fallback", func(t *testing.T) {
				downloader := sourceFixtureDownloader(t, func(req *http.Request) (*http.Response, error) {
					switch req.URL.Path {
					case "/expired.m3u8":
						return sourceFixtureResponse(req, fixture.ExpiredStatus, fixture.ExpiredBody), nil
					case "/verification.m3u8":
						return sourceFixtureResponse(req, 200, fixture.ExpiredBody), nil
					case "/valid.m3u8":
						return sourceFixtureResponse(req, 200, fixture.Playlist), nil
					default:
						t.Fatalf("unexpected fixture resource %s", req.URL)
						return nil, nil
					}
				})
				candidates := []providerMedia{{URL: "https://media.example.test/expired.m3u8"}, {URL: "https://media.example.test/verification.m3u8"}, {URL: "https://media.example.test/valid.m3u8"}}
				media, err := downloader.resolvePlaylistCandidates(context.Background(), candidates)
				if err != nil || !strings.HasSuffix(media.URL, "/valid.m3u8") || media.Duration != 3*time.Second {
					t.Fatal("playback fallback accepted verification or lost valid media", media, err)
				}
			})
			capabilities := adapter.capabilities()
			for _, operation := range []string{"catalog", "detail", "categories", "search", "page", "search-page"} {
				if operation == "categories" && !capabilities.Categories || operation == "search" && !capabilities.Search.Online || operation == "page" && !capabilities.CatalogPaged || operation == "search-page" && !capabilities.Search.Paged {
					continue
				}
				t.Run(operation+"-expired", func(t *testing.T) {
					requests := 0
					transport := sourceFixtureTransport(func(req *http.Request) (*http.Response, error) {
						requests++
						if strings.Contains(req.URL.Path, ".jpg") || strings.Contains(req.URL.Path, ".png") {
							t.Fatal("image request is forbidden")
						}
						return sourceFixtureResponse(req, fixture.ExpiredStatus, fixture.ExpiredBody), nil
					})
					engine := sourceFixtureEngine(t, transport)
					engine.downloader.client.Transport = transport
					ctx, cancel := context.WithTimeout(context.Background(), 2*time.Second)
					defer cancel()
					var failure error
					switch operation {
					case "catalog", "page":
						page := 1
						if operation == "page" {
							page = 2
						}
						result, err := adapter.catalogPage(ctx, engine, page, "")
						failure = err
						if operation == "page" && requests == 0 && !result.HasMore && len(result.Items) == 0 {
							return
						}
						if len(result.Items) != 0 {
							t.Fatal("verification page became catalog")
						}
					case "detail":
						_, _, chapters, err := adapter.detailDrama(ctx, engine.downloader, fixture.SourceID)
						failure = err
						if len(chapters) != 0 {
							t.Fatal("verification page became episodes")
						}
					case "categories":
						categories, err := adapter.categories(ctx, engine, false)
						if err == nil && len(categories) > 0 {
							return
						}
						failure = err
					case "search", "search-page":
						page := 1
						if operation == "search-page" {
							page = 2
						}
						result, err := adapter.search(ctx, engine, fixture.Title, page)
						failure = err
						if len(result.Items) != 0 {
							t.Fatal("verification page became search results")
						}
						if err == nil && result.Warning != "" {
							return
						}
					}
					if failure == nil {
						t.Fatal("expired provider response was silently accepted")
					}
					if operation == "catalog" || operation == "page" || operation == "detail" {
						var typed *nativeProviderError
						if !errors.As(failure, &typed) || typed.source != fixture.Source {
							t.Fatal("provider identity was lost", failure)
						}
					}
				})
			}
		})
	}
	if len(seen) != len(adapters) {
		t.Fatalf("fixtures %d do not cover adapters %d", len(seen), len(adapters))
	}
}
