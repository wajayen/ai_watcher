package main

import (
	"fmt"
	"io"

	fhttp "github.com/bogdanfinn/fhttp"
	tlsclient "github.com/bogdanfinn/tls-client"
	"github.com/bogdanfinn/tls-client/profiles"
)

func fetch(url string, referer, origin string) {
	client, _ := tlsclient.NewHttpClient(tlsclient.NewNoopLogger(),
		tlsclient.WithClientProfile(profiles.Chrome_120),
		tlsclient.WithRandomTLSExtensionOrder(),
		tlsclient.WithDisableHttp3(),
		tlsclient.WithTimeoutSeconds(30),
	)
	req, _ := fhttp.NewRequest("GET", url, nil)
	req.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36")
	req.Header.Set("Accept", "*/*")
	req.Header.Set("Accept-Language", "zh-TW,zh;q=0.9,en-US;q=0.8,en;q=0.7")
	if referer != "" {
		req.Header.Set("Referer", referer)
	}
	if origin != "" {
		req.Header.Set("Origin", origin)
	}
	resp, err := client.Do(req)
	if err != nil {
		fmt.Printf("%-70s referer=%-20s ERR=%v\n", url, referer, err)
		return
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 200000))
	fmt.Printf("%-70s referer=%-20s status=%d len=%d head=%s\n", url, referer, resp.StatusCode, len(body), string(body[:min(120, len(body))]))
}

func min(a, b int) int {
	if a < b {
		return a
	}
	return b
}

func main() {
	m3u8 := "https://akuma-trstin.mushroomtrack.com/hls/upnIGQYEvuL20ye1rcYKsw/1798079705/64000/64189/64189.m3u8"
	fetch(m3u8, "", "")
	fetch(m3u8, "https://jable.tv/", "https://jable.tv")
}
