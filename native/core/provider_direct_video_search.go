package core

import (
	"bytes"
	"context"
	"errors"
	"net/url"
	"strconv"
	"strings"
	"time"

	"golang.org/x/net/html"
)

func (site directVideoSite) searchAddress(query string, page int) string {
	target, _ := url.Parse(site.base)
	values := url.Values{}
	switch site.id {
	case sourceAVBebe:
		target.Path = "/"
		if page > 1 {
			target.Path = "/page/" + strconv.Itoa(page)
		}
		values.Set("s", query)
	case source18JAV:
		target.Path = "/search/" + query + "/"
		target.RawPath = "/search/" + url.PathEscape(query) + "/"
		if page > 1 {
			values.Set("mode", "async")
			values.Set("function", "get_block")
			values.Set("block_id", "list_videos_videos_list_search_result")
			values.Set("from_videos", strconv.Itoa(page))
			values.Set("from_albums", strconv.Itoa(page))
		}
	case sourceTinyAVideo:
		target.Path = "/search"
		values.Set("fulltext", query)
		if page > 1 {
			values.Set("page", strconv.Itoa(page-1))
		}
	case sourceAVJoy:
		target.Path = "/search/videos/" + query
		target.RawPath = "/search/videos/" + url.PathEscape(query)
	case sourceMissav:
		target.Path = "/search/" + query
		target.RawPath = "/search/" + url.PathEscape(query)
		if page > 1 {
			values.Set("page", strconv.Itoa(page))
		}
	case sourceJable:
		target.Path = "/search/" + query + "/"
		target.RawPath = "/search/" + url.PathEscape(query) + "/"
	case sourceHanime1:
		target.Path = "/search"
		values.Set("q", query)
		if page > 1 {
			values.Set("page", strconv.Itoa(page))
		}
	
		target.Path = "/"
		values.Set("s", query)
		if page > 1 {
			values.Set("page", strconv.Itoa(page))
		}
	
		target.Path = "/search"
		values.Set("text", query)
	case sourceHayav:
		target.Path = "/search"
		values.Set("q", query)
	
		target.Path = "/tw/search"
		values.Set("q", query)
	
		target.Path = "/zh/"
		values.Set("s", query)
	
		target.Path = "/zh/search/" + query
		target.RawPath = "/zh/search/" + url.PathEscape(query) + "/"
	
		target.Path = "/main/search"
		values.Set("string", query)
	
		target.Path = "/index.php"
		values.Set("s", "vod-search")
		values.Set("wd", query)
	
		target.Path = "/search/"
		values.Set("show", "searchkey")
		values.Set("keyboard", query)
	
		target.Path = "/search/-------------.html"
		values.Set("wd", query)
	
		target.Path = "/vodsearch/-------------.html"
		values.Set("wd", query)
	}
	target.RawQuery = values.Encode()
	return target.String()
}

func (site directVideoSite) searchPage(ctx context.Context, d *Downloader, query string, page int) (nativeProviderSearchPage, error) {
	query = strings.TrimSpace(query)
	if query == "" || len([]rune(query)) > 128 || page < 1 || page > 10000 {
		return nativeProviderSearchPage{}, errors.New("搜尋關鍵字或頁碼無效")
	}
	if site.id == sourceAVJoy && page > 1 {
		return nativeProviderSearchPage{Items: []Drama{}}, nil
	}
	address := site.searchAddress(query, page)
	body, err := site.fetchWithMirrors(ctx, d, address)
	if err != nil {
		return nativeProviderSearchPage{}, err
	}
	document, err := html.Parse(strings.NewReader(body))
	if err != nil {
		return nativeProviderSearchPage{}, errors.New("搜尋頁無法解析")
	}
	var scope *html.Node
	var visit func(*html.Node)
	visit = func(node *html.Node) {
		if scope != nil {
			return
		}
		if node.Type == html.ElementNode {
			for _, attr := range node.Attr {
				if (site.id == sourceAVBebe && attr.Key == "class" && directVideoClass(attr.Val, "jeg_posts_wrap")) ||
					(site.id == source18JAV && attr.Key == "id" && attr.Val == "list_videos_videos_list_search_result") ||
					(site.id == sourceTinyAVideo && attr.Key == "class" && directVideoClass(attr.Val, "view-id-search")) ||
					(site.id == sourceJable && attr.Key == "id" && attr.Val == "list_videos_videos_list_search_result") ||
					(site.id == sourceAVJoy && attr.Key == "class" && directVideoClass(attr.Val, "content-left")) {
					scope = node
					return
				}
			}
		}
		for child := node.FirstChild; child != nil; child = child.NextSibling {
			visit(child)
		}
	}
	visit(document)
	if scope == nil && directVideoFallbackScope(site.id) {
		scope = document
	}
	if scope == nil {
		select {
		case <-ctx.Done():
			return nativeProviderSearchPage{}, ctx.Err()
		case <-time.After(5 * time.Second):
		}
		body, err = site.fetchWithMirrors(ctx, d, site.searchAddress(query, page))
		if err != nil {
			return nativeProviderSearchPage{}, err
		}
		document, err = html.Parse(strings.NewReader(body))
		if err != nil {
			return nativeProviderSearchPage{}, errors.New("搜尋頁無法解析")
		}
		scope = nil
		visit(document)
		if scope == nil && directVideoFallbackScope(site.id) {
			scope = document
		}
	}
	if scope == nil {
		return nativeProviderSearchPage{}, errors.New("未找到搜尋結果區塊，請稍後重試")
	}
	var fragment bytes.Buffer
	if err := html.Render(&fragment, scope); err != nil {
		return nativeProviderSearchPage{}, errors.New("搜尋結果無法解析")
	}
	items := site.parseCatalog(fragment.String())
	if len(items) == 0 {
		return nativeProviderSearchPage{}, errors.New("搜尋頁未回傳可辨識的影片目錄")
	}
	more := false
	if len(items) > 0 {
		switch site.id {
		case sourceAVBebe, sourceTinyAVideo, sourceHanime1:
			next, _ := url.Parse(site.searchAddress(query, page+1))
			base, _ := url.Parse(address)
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				candidate, err := url.Parse(extractAttr(opening+">", "href"))
				if err != nil {
					continue
				}
				candidate = base.ResolveReference(candidate)
				if providerMediaOrigin(candidate) == providerMediaOrigin(next) &&
					strings.TrimRight(candidate.Path, "/") == strings.TrimRight(next.Path, "/") &&
					candidate.Query().Encode() == next.Query().Encode() {
					more = true
					break
				}
			}
		case source18JAV:
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				if extractAttr(opening+">", "data-block-id") != "list_videos_videos_list_search_result" {
					continue
				}
				for _, parameter := range strings.Split(extractAttr(opening+">", "data-parameters"), ";") {
					key, value, ok := strings.Cut(parameter, ":")
					if ok && key == "from_videos+from_albums" && value == strconv.Itoa(page+1) {
						more = true
					}
				}
			}
		}
	}
	return nativeProviderSearchPage{Items: items, HasMore: more}, nil
}

func directVideoClass(value, name string) bool {
	for _, field := range strings.Fields(value) {
		if field == name {
			return true
		}
	}
	return false
}
