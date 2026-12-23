package core

import (
	"bytes"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"time"
)

func (d *Downloader) resolveHuangguoAIPlayback(ctx context.Context, sourceID string, episode int) (providerMedia, error) {
	if episode < 1 {
		return providerMedia{}, fmt.Errorf("黃果 AI 集數無效")
	}
	if _, err := strconv.ParseUint(sourceID, 10, 64); err != nil {
		return providerMedia{}, fmt.Errorf("黃果 AI 劇集 ID 無效")
	}
	baseURL := d.providerBaseURL(sourceHuangguoAI)
	endpoint := fmt.Sprintf("%s/api/videos/%s/episodes/%d/playback", baseURL, url.PathEscape(sourceID), episode)
	postBody, postErr := d.fetchHuangguoAIPlaybackResponse(ctx, endpoint, baseURL+"/")
	if postErr == nil {
		media, err := parseHuangguoAIPlaybackResponse([]byte(postBody), baseURL)
		if err == nil {
			return media, nil
		}
		postErr = err
	}
	allEndpoint := fmt.Sprintf("%s/api/videos/%s/playback", baseURL, url.PathEscape(sourceID))
	allBody, allErr := d.fetchHuangguoAIPlaybackResponse(ctx, allEndpoint, baseURL+"/")
	if allErr == nil {
		if media, err := parseHuangguoAIPlaybackResponse([]byte(allBody), baseURL); err == nil {
			return media, nil
		}
		allErr = fmt.Errorf("全集播放接口無可用串流")
	}
	legacyEndpoint := fmt.Sprintf("%s/api/videos/%s/play?ep=%d&page_texts=0", baseURL, url.PathEscape(sourceID), episode)
	legacyBody, legacyErr := d.fetchProviderText(ctx, legacyEndpoint, baseURL+"/")
	if legacyErr == nil {
		media, err := parseHuangguoAIPlaybackResponse([]byte(legacyBody), baseURL)
		if err == nil {
			return media, nil
		}
		legacyErr = err
	}
	return providerMedia{}, fmt.Errorf("播放 API 單集接口失敗：%v；全集接口失敗：%v；舊接口回退失敗：%w", postErr, allErr, legacyErr)
}

func (d *Downloader) fetchHuangguoAIPlaybackResponse(ctx context.Context, address, referer string) (string, error) {
	candidates := d.providerURLCandidates(address)
	var lastErr error
	for _, candidate := range candidates {
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, candidate, bytes.NewBufferString("{}"))
		if err != nil {
			return "", err
		}
		request.Header.Set("User-Agent", "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36")
		request.Header.Set("Accept", "application/json")
		request.Header.Set("Content-Type", "application/json")
		request.Header.Set("Referer", referer)
		timeout := providerTimeout
		if len(candidates) > 1 {
			timeout = 5 * time.Second
		}
		response, err := d.doCatalogRequestWithTimeout(request, timeout)
		if err != nil {
			lastErr = err
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
		closeErr := response.Body.Close()
		if readErr != nil {
			lastErr = readErr
			continue
		}
		if closeErr != nil {
			lastErr = closeErr
			continue
		}
		if len(body) > providerMaxBodyBytes {
			lastErr = fmt.Errorf("播放 API 回應過大")
			continue
		}
		if response.StatusCode < 200 || response.StatusCode >= 300 || catalogResponseBlockReason(response, body) != "" {
			lastErr = d.catalogResponseError(request, response, body)
			continue
		}
		if response.Request != nil && response.Request.URL != nil {
			d.providerMu.Lock()
			d.providerHosts[sourceHuangguoAI] = response.Request.URL.Scheme + "://" + response.Request.URL.Host
			d.providerMu.Unlock()
		}
		return string(body), nil
	}
	if lastErr == nil {
		lastErr = fmt.Errorf("沒有可用的黃果 AI 站點地址")
	}
	return "", fmt.Errorf("POST 黃果 AI 播放 API 失敗：%w", lastErr)
}

func parseHuangguoAIPlaybackResponse(body []byte, baseURL string) (providerMedia, error) {
	var payload map[string]json.RawMessage
	if err := json.Unmarshal(body, &payload); err != nil {
		return providerMedia{}, fmt.Errorf("播放 API 回應不是有效 JSON：%w", err)
	}
	message := rawJSONText(payload["msg"])
	if message == "" {
		message = rawJSONText(payload["message"])
	}
	if status, exists := payload["status"]; exists {
		statusText := rawJSONText(status)
		if statusText != "1" {
			return providerMedia{}, fmt.Errorf("播放 API status=%s：%s", statusText, message)
		}
	}
	for depth := 0; depth < 4; depth++ {
		mediaURL := firstNonEmpty(rawJSONText(payload["video_url"]), rawJSONText(payload["videoUrl"]))
		var streams map[string]json.RawMessage
		if len(payload["streams"]) > 0 {
			_ = json.Unmarshal(payload["streams"], &streams)
		}
		if mediaURL == "" && streams != nil {
			mediaURL = firstNonEmpty(rawJSONText(streams["main"]), rawJSONText(streams["video_url"]), rawJSONText(streams["videoUrl"]))
		}
		if mediaURL != "" {
			mediaURL = normalizeProviderMediaURL(baseURL+"/", mediaURL)
			if !isProviderHTTPMediaURL(mediaURL) {
				return providerMedia{}, fmt.Errorf("播放 API 回應的影片網址格式無效")
			}
			media := providerMedia{URL: mediaURL, Referer: baseURL + "/"}
			if streams != nil {
				if variant := firstNonEmpty(rawJSONText(streams["hevc"]), rawJSONText(payload["video_url_hevc"])); variant != "" {
					variant = normalizeProviderMediaURL(baseURL+"/", variant)
					if isProviderHTTPMediaURL(variant) && variant != mediaURL {
						media.Variants = append(media.Variants, providerMedia{URL: variant, Referer: media.Referer})
					}
				}
			}
			return media, nil
		}
		data := payload["data"]
		if len(data) == 0 {
			break
		}
		if err := json.Unmarshal(data, &payload); err != nil {
			break
		}
	}
	if message != "" {
		return providerMedia{}, fmt.Errorf("播放 API 未包含可播放串流：%s", message)
	}
	return providerMedia{}, fmt.Errorf("播放 API 未包含 video_url 或 data.streams.main")
}

func rawJSONText(raw json.RawMessage) string {
	if len(raw) == 0 || string(raw) == "null" {
		return ""
	}
	var value string
	if json.Unmarshal(raw, &value) == nil {
		return strings.TrimSpace(value)
	}
	return strings.TrimSpace(string(raw))
}
