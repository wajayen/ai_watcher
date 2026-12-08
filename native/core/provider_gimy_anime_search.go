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

func (d *Downloader) searchGimyAnime(ctx context.Context, query string, page int) (nativeProviderSearchPage, error) {
	query = strings.TrimSpace(query)
	if query == "" || len([]rune(query)) > 128 || page < 1 || page > 10000 {
		return nativeProviderSearchPage{}, errors.New("動漫搜尋關鍵字或頁碼無效")
	}
	ctx, cancel := context.WithTimeout(ctx, 25*time.Second)
	defer cancel()
	for offset := 0; offset < 4 && page+offset <= 10000; offset++ {
		current := page + offset
		values := url.Values{"wd": {query}, "page": {strconv.Itoa(current)}, "type": {"4"}}
		address := gimyAnimeBaseURL + "/vodsearch/-------------.html?" + values.Encode()
		body, err := d.fetchProviderText(ctx, address, gimyAnimeBaseURL+"/vodtype/4.html")
		if err != nil {
			return nativeProviderSearchPage{}, err
		}
		items, err := parseGimyAnimeSearch(body)
		if err != nil {
			return nativeProviderSearchPage{}, err
		}
		more := gimyAnimeSearchHasNext(body, address, query, current+1) && current < 10000
		if len(items) > 0 || !more || offset == 3 {
			return nativeProviderSearchPage{Items: items, HasMore: more, Page: current}, nil
		}
	}
	return nativeProviderSearchPage{Items: []Drama{}, Page: page}, nil
}

func parseGimyAnimeSearch(body string) ([]Drama, error) {
	document, err := html.Parse(strings.NewReader(body))
	if err != nil {
		return nil, errors.New("Gimy 動漫搜尋頁無法解析")
	}
	var content *html.Node
	var find func(*html.Node)
	find = func(node *html.Node) {
		if content != nil {
			return
		}
		if node.Type == html.ElementNode {
			for _, attr := range node.Attr {
				if attr.Key == "id" && attr.Val == "content" {
					content = node
					return
				}
			}
		}
		for child := node.FirstChild; child != nil; child = child.NextSibling {
			find(child)
		}
	}
	find(document)
	if content == nil {
		return nil, errors.New("Gimy 未提供搜尋結果區塊，請稍後重試")
	}
	items := []Drama{}
	seen := map[string]bool{}
	var visit func(*html.Node)
	visit = func(node *html.Node) {
		card := false
		if node.Type == html.ElementNode {
			for _, attr := range node.Attr {
				if attr.Key == "class" && directVideoClass(attr.Val, "news-box-txt") {
					card = true
					break
				}
			}
		}
		if card {
			var fragment bytes.Buffer
			if html.Render(&fragment, node) != nil {
				return
			}
			markup := fragment.String()
			anime := false
			for _, link := range reDirectVideoLink.FindAllStringSubmatch(markup, -1) {
				opening, _, _ := strings.Cut(link[0], ">")
				target, err := url.Parse(resolveProviderURL(gimyAnimeBaseURL, extractAttr(opening+">", "href")))
				if err != nil || target.Host != "gimy.tw" {
					continue
				}
				category := strings.TrimSuffix(strings.TrimPrefix(target.Path, "/vodtype/"), ".html")
				if strings.HasPrefix(target.Path, "/vodtype/") && validGimyAnimeCategory(category) {
					anime = true
					break
				}
			}
			if anime {
				for _, item := range parseGimyAnimeCatalog(markup) {
					if !seen[item.ID] {
						seen[item.ID] = true
						items = append(items, item)
					}
				}
			}
			return
		}
		for child := node.FirstChild; child != nil; child = child.NextSibling {
			visit(child)
		}
	}
	visit(content)
	return items, nil
}

func gimyAnimeSearchHasNext(body, address, query string, page int) bool {
	base, _ := url.Parse(address)
	path := "/vodsearch/" + query + "----------" + strconv.Itoa(page) + "---"
	for _, link := range reDirectVideoLink.FindAllStringSubmatch(body, -1) {
		opening, _, _ := strings.Cut(link[0], ">")
		target, err := url.Parse(extractAttr(opening+">", "href"))
		if err != nil {
			continue
		}
		target = base.ResolveReference(target)
		if target.Host != base.Host {
			continue
		}
		if target.Path == path+"/type/4.html" || target.Path == path+".html" {
			return true
		}
		if target.Path == base.Path && target.Query().Get("wd") == query && target.Query().Get("page") == strconv.Itoa(page) {
			return true
		}
	}
	return false
}
