package main

import (
	"fmt"
	"io"
	"strings"

	fhttp "github.com/bogdanfinn/fhttp"
	tlsclient "github.com/bogdanfinn/tls-client"
	"github.com/bogdanfinn/tls-client/profiles"
)

var targets = []string{
	"https://missav.ws/dldss-588",
	"https://missav.ws/",
	"https://missav.ws/search/mkmp-777",
	"https://jable.tv/videos/mkmp-777/",
	"https://jable.tv/search/mkmp-777/",
	"https://jable.tv/",
}

func main() {
	list := []struct {
		name string
		id   profiles.ClientProfile
	}{
		{"Chrome_150", profiles.Chrome_150},
		{"Chrome_120", profiles.Chrome_120},
		{"Safari_IOS_17_0", profiles.Safari_IOS_17_0},
		{"Firefox_133", profiles.Firefox_133},
	}
	for _, target := range targets {
		for _, p := range list {
			client, err := tlsclient.NewHttpClient(tlsclient.NewNoopLogger(),
				tlsclient.WithClientProfile(p.id),
				tlsclient.WithRandomTLSExtensionOrder(),
				tlsclient.WithDisableHttp3(),
				tlsclient.WithTimeoutSeconds(30),
				tlsclient.WithCookieJar(tlsclient.NewCookieJar()),
			)
			if err != nil {
				fmt.Printf("%-40s %-16s clientErr=%v\n", target, p.name, err)
				continue
			}
			req, _ := fhttp.NewRequest("GET", target, nil)
			req.Header.Set("Sec-Ch-Ua", "\"Google Chrome\";v=\"120\", \"Not?A_Brand\";v=\"8\", \"Chromium\";v=\"120\"")
			req.Header.Set("Sec-Ch-Ua-Mobile", "?0")
			req.Header.Set("Sec-Ch-Ua-Platform", "\"Windows\"")
			req.Header.Set("Upgrade-Insecure-Requests", "1")
			req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36")
			req.Header.Set("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,image/avif,image/webp,image/apng,*/*;q=0.8,application/signed-exchange;v=b3;q=0.7")
			req.Header.Set("Accept-Encoding", "gzip, deflate, br")
			req.Header.Set("Accept-Language", "zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7")
			if strings.Contains(target, "jable.tv") {
				req.Header.Set("Referer", "https://jable.tv/")
			}
			resp, err := client.Do(req)
			if err != nil {
				fmt.Printf("%-40s %-16s ERR=%v\n", target, p.name, err)
				continue
			}
			body, _ := io.ReadAll(io.LimitReader(resp.Body, 400000))
			resp.Body.Close()
			marks := []string{}
			lower := strings.ToLower(string(body))
			for _, key := range []string{"m3u8", "hlsurl", "list_videos_videos_list_search_result", "og:image", "just a moment", "cf-mitigated"} {
				if strings.Contains(lower, key) {
					marks = append(marks, key)
				}
			}
			fmt.Printf("%-40s %-16s status=%d bytes=%d marks=%s\n", target, p.name, resp.StatusCode, len(body), strings.Join(marks, ","))
		}
	}
}
