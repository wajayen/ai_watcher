package main

import (
	"context"
	"fmt"
	"os"
	"regexp"
	"strings"
	"time"

	core "duanjuapp/native/core"
)

func main() {
	dir := os.Args[1]
	urls := os.Args[2:]
	u := core.NewEdgeUnlockerForVerify(dir)
	
	ctx, cancel := context.WithTimeout(context.Background(), 600*time.Second)
	defer cancel()
	m3u8Re := regexp.MustCompile(`(?i)https?://[^\s"'<>\\]+\.m3u8(?:\?[^\s"'<>\\]*)?`)
	keyRe := regexp.MustCompile(`(?i)#EXT-X-KEY:METHOD=AES-128,URI="([^"]+)"`)
	linkRe := regexp.MustCompile(`href="(/[^"]+)"`)
	for i, target := range urls {
		u.SetAccept(siteAccept(target))
		html, err := u.FetchPageForVerify(ctx, target)
		if err != nil {
			fmt.Printf("%s -> ERROR %v\n", target, err)
			continue
		}
		fname := fmt.Sprintf("dump_%d.html", i)
		_ = os.WriteFile(fname, []byte(html), 0600)
		fmt.Printf("%s -> OK html=%d\n", target, len(html))
		for _, m := range m3u8Re.FindAllString(html, -1) {
			fmt.Printf("  M3U8 %s\n", m)
		}
		for _, m := range keyRe.FindAllStringSubmatch(html, -1) {
			fmt.Printf("  KEYURI %s\n", m[1])
		}
		if strings.Contains(target, "missav") {
			seen := map[string]bool{}
			for _, m := range linkRe.FindAllStringSubmatch(html, -1) {
				l := m[1]
				if strings.HasPrefix(l, "/dm339/") && strings.Count(l, "/") == 2 && !seen[l] {
					seen[l] = true
					if len(seen) <= 2 {
						fmt.Printf("  DETAIL %s\n", l)
					}
				}
			}
		}
		if strings.Contains(target, "jable.tv") && !strings.Contains(target, "/videos/") {
			seen := map[string]bool{}
			for _, m := range linkRe.FindAllStringSubmatch(html, -1) {
				l := m[1]
				if strings.HasPrefix(l, "/videos/") && !seen[l] {
					seen[l] = true
					fmt.Printf("  DETAIL %s\n", l)
					if len(seen) >= 2 {
						break
					}
				}
			}
		}
	}
}

func siteAccept(target string) func(string, string, string) bool {
	if strings.Contains(target, "missav") {
		return func(targetURL, href, html string) bool {
			if !strings.Contains(href, "missav.ws") {
				return false
			}
			if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") {
				return false
			}
			return strings.Contains(html, "video.player") || strings.Contains(html, "surrit.com") || strings.Contains(html, ".m3u8")
		}
	}
	if strings.Contains(target, "jable") {
		return func(targetURL, href, html string) bool {
			if !strings.Contains(href, "jable.tv") {
				return false
			}
			if strings.Contains(html, "Just a moment") || strings.Contains(html, "cf-mitigated") {
				return false
			}
			return strings.Contains(html, ".m3u8") || strings.Contains(html, "hls") || strings.Contains(html, "videos/")
		}
	}
	return core.AcceptGeneric
}
