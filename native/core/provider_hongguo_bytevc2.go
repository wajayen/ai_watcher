package core

import (
	"bytes"
	"context"
	"crypto/aes"
	"io"
	"net/http"
	"sort"
	"strings"
)

const hongguoByteVC2ProbeBytes = 131072

// probeByteVC2Container 讀取媒體開頭位元組，判斷 MP4 容器是否使用
// ExoPlayer 無法解碼的 ByteVC2（VVC 系）編碼。
func probeByteVC2Container(ctx context.Context, d *Downloader, media providerMedia) (bool, error) {
	if media.URL == "" {
		return false, nil
	}
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, media.URL, nil)
	if err != nil {
		return false, err
	}
	request.Header.Set("Range", "bytes=0-131071")
	request.Header.Set("User-Agent", userAgent)
	if strings.TrimSpace(media.Referer) != "" {
		request.Header.Set("Referer", media.Referer)
	}
	response, err := d.client.Do(request)
	if err != nil {
		return false, err
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK && response.StatusCode != http.StatusPartialContent {
		return false, nil
	}
	head, err := io.ReadAll(io.LimitReader(response.Body, hongguoByteVC2ProbeBytes))
	if err != nil {
		return false, err
	}
	return bytes.Contains(head, []byte("bvc2")), nil
}

// preferHongguoPlainVariant 當選中的播放地址是 ByteVC2 容器時，
// 依畫質由高至低改選第一個未加密的備援線路，避免播放器解碼失敗。
func (d *Downloader) preferHongguoPlainVariant(ctx context.Context, selected *providerMedia) (bool, error) {
	if len(selected.Variants) == 0 {
		return false, nil
	}
	if len(selected.CENCKey) == aes.BlockSize {
		// ByteVC2 容器已帶 16 位元組 ContentKey：改由播放層 decryption_key 解密，保留 1080p 原畫。
		return false, nil
	}
	encrypted, err := probeByteVC2Container(ctx, d, *selected)
	if err != nil {
		return false, err
	}
	if !encrypted {
		return false, nil
	}
	ordered := append([]providerMedia(nil), selected.Variants...)
	sort.SliceStable(ordered, func(i, j int) bool { return ordered[i].Quality > ordered[j].Quality })
	probed := 0
	for _, candidate := range ordered {
		if probed >= 4 {
			break
		}
		probed++
		plain, err := probeByteVC2Container(ctx, d, candidate)
		if err != nil {
			continue
		}
		if !plain {
			candidate.Variants = nil
			*selected = candidate
			return true, nil
		}
	}
	return false, nil
}
