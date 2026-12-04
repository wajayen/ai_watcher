package core

import (
	"context"
	"encoding/json"
	"fmt"
	"net/url"
	"strconv"
	"strings"
)

func (d *Downloader) resolveHuangguoAIPlayback(ctx context.Context, sourceID string, episode int) (providerMedia, error) {
	if episode < 1 {
		return providerMedia{}, fmt.Errorf("黃果 AI 集數無效")
	}
	if _, err := strconv.ParseUint(sourceID, 10, 64); err != nil {
		return providerMedia{}, fmt.Errorf("黃果 AI 劇集 ID 無效")
	}
	baseURL := d.providerBaseURL(sourceHuangguoAI)
	address := fmt.Sprintf("%s/api/videos/%s/play?ep=%d&page_texts=0", baseURL, url.PathEscape(sourceID), episode)
	body, err := d.fetchProviderText(ctx, address, baseURL+"/")
	if err != nil {
		return providerMedia{}, fmt.Errorf("播放 API 請求失敗：%w", err)
	}
	playURL, message, err := parseHuangguoAIPlaybackResponse([]byte(body), baseURL)
	if err != nil {
		if message != "" {
			return providerMedia{}, fmt.Errorf("播放 API：%s", message)
		}
		return providerMedia{}, err
	}
	return providerMedia{URL: playURL, Referer: baseURL + "/"}, nil
}

func parseHuangguoAIPlaybackResponse(body []byte, baseURL string) (string, string, error) {
	var payload map[string]json.RawMessage
	if err := json.Unmarshal(body, &payload); err != nil {
		return "", "", fmt.Errorf("播放 API 回應不是有效 JSON：%w", err)
	}
	message := rawJSONText(payload["msg"])
	if message == "" {
		message = rawJSONText(payload["message"])
	}
	if status, exists := payload["status"]; exists {
		statusText := rawJSONText(status)
		if statusText != "1" {
			return "", message, fmt.Errorf("status=%s", statusText)
		}
	}
	for depth := 0; depth < 4; depth++ {
		if mediaURL := firstNonEmpty(rawJSONText(payload["video_url"]), rawJSONText(payload["videoUrl"])); mediaURL != "" {
			mediaURL = normalizeProviderMediaURL(baseURL+"/", mediaURL)
			if isProviderHTTPMediaURL(mediaURL) {
				return mediaURL, "", nil
			}
			return "", message, fmt.Errorf("播放 API 回應的影片網址格式無效")
		}
		data := payload["data"]
		if len(data) == 0 {
			break
		}
		if err := json.Unmarshal(data, &payload); err != nil {
			break
		}
	}
	return "", message, fmt.Errorf("播放 API 未包含 video_url")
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
