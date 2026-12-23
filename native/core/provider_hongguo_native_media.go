package core

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha512"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

func (downloader *Downloader) resolveHongguoAppMedia(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果视频 ID 无效")
	}
	legacyPayload := map[string]any{
		"video_id": videoID, "content_type": 1,
		"biz_param": map[string]any{"need_all_video_definition": true, "video_platform": 3},
	}
	modelPayload := hongguoAppModelPayload(videoID, "1004")
	preloadPayload := hongguoAppPreloadPayload(videoID)
	routes := []hongguoAppRoute{
		{base: hongguoAppBaseURL, path: "/novel/player/video_model/v1/", method: http.MethodPost, versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
		{base: hongguoAppBaseURL, path: "/novel/player/multi_video_model/player/v1", method: http.MethodPost, versionCode: "74332", versionName: "7.4.3.32", payload: modelPayload},
		{base: hongguoAppFallbackBaseURL, path: "/novel/player/multi_video_model/player/v1", method: http.MethodPost, versionCode: "74332", versionName: "7.4.3.32", payload: modelPayload},
		{base: hongguoAppBaseURL, path: "/reading/bookapi/video_tab/multi_video_model/v1/", method: http.MethodGet, versionCode: "74532", versionName: "7.4.5.32", query: hongguoVideoTabQuery(videoID)},
		{base: "https://api5-normal-sinfonlinec.fqnovel.com", path: "/novel/player/video_model/v1/", method: http.MethodPost, versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
		{base: "https://reading.snssdk.com", path: "/novel/player/multi_video_model/preload/v1", method: http.MethodPost, versionCode: "74532", versionName: "7.4.5.32", payload: preloadPayload},
		{base: hongguoAppBaseURL, path: "/novel/player/multi_video_model/v1/", method: http.MethodPost, versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
	}
	var lastErr error
	for _, route := range routes {
		method := route.method
		if method == "" {
			method = http.MethodPost
		}
		result, err := downloader.hongguoAppRequest(ctx, method, route.path, route.query, route.payload, hongguoAppRouteOverride{base: route.base, versionCode: route.versionCode, versionName: route.versionName})
		if err != nil {
			lastErr = err
			continue
		}
		model, ok := findHongguoVideoModel(result, videoID)
		if !ok {
			lastErr = errors.New("红果 App 接口未返回播放信息")
			continue
		}
		media, err := selectHongguoAppMedia(model)
		if err == nil {
			return media, nil
		}
		lastErr = err
		if fallbackMedia, fallbackErr := downloader.resolveHongguoFallbackMedia(ctx, model); fallbackErr == nil {
			return fallbackMedia, nil
		}
	}
	return providerMedia{}, lastErr
}

type hongguoAppRoute struct {
	base        string
	path        string
	method      string
	versionCode string
	versionName string
	payload     map[string]any
	query       url.Values
}

func hongguoAppModelPayload(videoID, contentType string) map[string]any {
	return map[string]any{
		"video_id": videoID, "content_type": contentType,
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 1, "disable_digg_stat": false,
			"disable_video_relate_book": false, "need_all_video_definition": true,
			"need_mp4_align": false, "use_os_player": false, "use_server_dns": false,
			"video_platform": 1024,
		},
		"mixed_video_id_map": map[string]any{"1004": []string{videoID}},
		"dr_scene":           "player",
	}
}

func hongguoAppPreloadPayload(videoID string) map[string]any {
	return map[string]any{
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 2, "disable_digg_stat": false,
			"need_all_video_definition": true, "need_mp4_align": false,
			"use_os_player": false, "use_server_dns": false, "video_platform": 1024,
		},
		"dr_scene":           "preload",
		"mixed_video_id_map": map[string]any{"1004": []string{videoID}},
	}
}

// findHongguoFallbackAddress 在整個回應中搜尋可用的 fallback_api 位址（模型節點可能漏掉此欄位）。
func findHongguoFallbackAddress(result map[string]any) string {
	var found string
	var walk func(value any, depth int) bool
	walk = func(value any, depth int) bool {
		if depth > 5 || found != "" {
			return false
		}
		switch current := value.(type) {
		case map[string]any:
			if text := strings.TrimSpace(mapString(current, "fallback_api")); text != "" && isProviderHTTPMediaURL(text) {
				found = text
				return true
			}
			for _, child := range current {
				if walk(child, depth+1) {
					return true
				}
			}
		case []any:
			for _, child := range current {
				if walk(child, depth+1) {
					return true
				}
			}
		}
		return false
	}
	walk(result, 0)
	return found
}

func findHongguoVideoModel(result map[string]any, videoID string) (map[string]any, bool) {
	var candidates []map[string]any
	seen := map[string]bool{}
	var walk func(value any, depth int)
	walk = func(value any, depth int) {
		if depth > 8 {
			return
		}
		switch current := value.(type) {
		case map[string]any:
			for _, key := range []string{"video_model", "video_model_data", "video_info", "play_info"} {
				for _, decoded := range decodeHongguoJSONValue(current[key]) {
					marker := fmt.Sprintf("%p", decoded)
					if seen[marker] {
						continue
					}
					seen[marker] = true
					candidates = append(candidates, decoded)
					walk(decoded, depth+1)
				}
			}
			if data, ok := current["data"].(map[string]any); ok {
				if modelData, ok := data["video_model_data"].(map[string]any); ok && len(modelData) > 0 {
					if entry, ok := modelData[videoID].(map[string]any); ok && len(entry) > 0 {
						candidates = append(candidates, entry)
					}
					for _, child := range modelData {
						if entry, ok := child.(map[string]any); ok && len(entry) > 0 {
							candidates = append(candidates, entry)
						}
					}
				}
			}
			for _, child := range current {
				walk(child, depth+1)
			}
		case []any:
			for _, child := range current {
				walk(child, depth+1)
			}
		}
	}
	walk(result, 0)
	for _, candidate := range candidates {
		if len(hongguoVideoListVariants(candidate)) > 0 {
			return candidate, true
		}
	}
	if len(candidates) > 0 {
		return candidates[0], true
	}
	return nil, false
}

// decodeHongguoJSONValue 把可能為物件、JSON 字串或 base64 JSON 字串的值展開為模型列表，
// 避免真正含 video_list 的模型藏在巢狀 JSON 字串時被漏掉。
func decodeHongguoJSONValue(value any) []map[string]any {
	switch current := value.(type) {
	case map[string]any:
		if len(current) > 0 {
			return []map[string]any{current}
		}
	case string:
		trimmed := strings.TrimSpace(current)
		if trimmed == "" {
			return nil
		}
		var out []map[string]any
		if decoded := decodeHongguoJSONText(trimmed); decoded != nil {
			out = append(out, decoded)
		}
		if raw, err := decodeHongguoBase64(trimmed); err == nil {
			if decoded := decodeHongguoJSONText(string(raw)); decoded != nil {
				out = append(out, decoded)
			}
		}
		return out
	}
	return nil
}

func decodeHongguoJSONText(trimmed string) map[string]any {
	var decoded map[string]any
	decoder := json.NewDecoder(strings.NewReader(trimmed))
	decoder.UseNumber()
	if err := decoder.Decode(&decoded); err == nil && len(decoded) > 0 {
		return decoded
	}
	return nil
}

// hongguoVideoListVariants 兼容 video_list 為陣列、物件或 JSON 字串的三種回傳形態。
func hongguoVideoListVariants(model map[string]any) []any {
	raw := model["video_list"]
	if text, ok := raw.(string); ok {
		if decoded := decodeHongguoVideoListText(strings.TrimSpace(text)); len(decoded) > 0 {
			return decoded
		}
	}
	return flattenHongguoVideoList(raw)
}

func flattenHongguoVideoList(raw any) []any {
	variants := anyList(raw)
	if rows, ok := raw.(map[string]any); ok && len(variants) == 0 {
		keys := make([]string, 0, len(rows))
		for key := range rows {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			variants = append(variants, rows[key])
		}
	}
	return variants
}

func decodeHongguoVideoListText(trimmed string) []any {
	if trimmed == "" {
		return nil
	}
	if decoded, err := decodeHongguoBase64(trimmed); err == nil {
		trimmed = strings.TrimSpace(string(decoded))
	}
	var parsed map[string]any
	decoder := json.NewDecoder(strings.NewReader(trimmed))
	decoder.UseNumber()
	if err := decoder.Decode(&parsed); err != nil {
		return nil
	}
	return flattenHongguoVideoList(parsed["video_list"])
}

func selectHongguoAppMedia(model map[string]any) (providerMedia, error) {
	variants := hongguoVideoListVariants(model)
	duration, _ := strconv.ParseFloat(mapString(model, "video_duration", "duration"), 64)
	var keyErr error
	type scoredMedia struct {
		media       providerMedia
		qualityType int
		span        int
		bitrate     int
		h264        bool
	}
	var choices []scoredMedia
	for _, row := range variants {
		variant, _ := row.(map[string]any)
		meta := nestedMap(variant, "video_meta")
		codec := strings.ToLower(mapString(meta, "codec_type"))
		if codec == "bytevc2" || strings.Contains(strings.ToLower(mapString(variant, "gear_des_key")), "bytevc2") {
			continue
		}
		addresses := hongguoMediaAddresses(variant)
		if len(addresses) == 0 {
			continue
		}
		media := providerMedia{Referer: "https://novel.snssdk.com/", Duration: time.Duration(duration * float64(time.Second))}
		encryption := nestedMap(variant, "encrypt_info")
		spade := mapString(encryption, "spade_a")
		if spade != "" || encryption["encrypt"] == true || mapString(encryption, "encryption_method") == "cenc-aes-ctr" {
			var err error
			media.CENCKey, err = hongguoContentKey(spade)
			if err != nil {
				keyErr = err
				continue
			}
		}
		height, _ := strconv.Atoi(mapString(meta, "vheight"))
		if definition, err := strconv.Atoi(hongguoQualityNumber.FindString(mapString(meta, "definition"))); err == nil && definition > 0 {
			height = definition
		} else if width, _ := strconv.Atoi(mapString(meta, "vwidth")); width > 0 && (height == 0 || width < height) {
			height = width
		}
		media.Quality = height
		qualityType, _ := strconv.Atoi(mapString(meta, "quality_type"))
		span := 0
		if vwidth, err := strconv.Atoi(mapString(meta, "vwidth")); err == nil && vwidth > span {
			span = vwidth
		}
		if vheight, err := strconv.Atoi(mapString(meta, "vheight")); err == nil && vheight > span {
			span = vheight
		}
		if span == 0 {
			span = height
		}
		bitrate, _ := strconv.Atoi(mapString(meta, "bitrate"))
		isH264 := codec == "h264" || codec == "avc1"
		for _, address := range addresses {
			media.URL = address
			choices = append(choices, scoredMedia{media: media, qualityType: qualityType, span: span, bitrate: bitrate, h264: isH264})
		}
	}
	if len(choices) > 0 {
		sort.SliceStable(choices, func(i, j int) bool {
			a, b := choices[i], choices[j]
			if a.span != b.span {
				return a.span > b.span
			}
			if a.qualityType != b.qualityType {
				return a.qualityType < b.qualityType
			}
			if a.bitrate != b.bitrate {
				return a.bitrate > b.bitrate
			}
			return a.h264 && !b.h264
		})
		selected := choices[0].media
		for _, choice := range choices {
			selected.Variants = append(selected.Variants, choice.media)
		}
		return selected, nil
	}
	if keyErr != nil {
		return providerMedia{}, fmt.Errorf("红果 App 媒体密钥不可用: %w", keyErr)
	}
	return providerMedia{}, errors.New("红果 App 未返回兼容的媒体，已跳过不支持的编码")
}

func hongguoMediaAddresses(info map[string]any) []string {
	var addresses []string
	seen := map[string]bool{}
	var add func(any)
	add = func(value any) {
		switch value := value.(type) {
		case string:
			address := strings.TrimSpace(value)
			if len(address) > 8192 {
				return
			}
			if !isProviderHTTPMediaURL(address) {
				decoded, err := decodeHongguoBase64(address)
				if err != nil {
					return
				}
				address = strings.TrimSpace(string(decoded))
			}
			if isProviderHTTPMediaURL(address) && !seen[address] {
				seen[address] = true
				addresses = append(addresses, address)
			}
		case []any:
			for _, item := range value {
				add(item)
			}
		}
	}
	for _, key := range []string{"main_url", "backup_url", "backup_url_1", "backup_url_2", "backup_urls", "url_list"} {
		add(info[key])
	}
	return addresses
}

const hongguoFallbackPlaySalt = "4dd4c2e6b83162090e52b3c7a6733ba41cb2462b829ab58a196b39db57177524f49baf7f08e8d68d26a72e37c1a95a2f1f05a51892aef2949732b62a38aadd58"

func hongguoVideoTabQuery(videoID string) url.Values {
	return url.Values{
		"video_id":                  {videoID},
		"video_id_type":             {"0"},
		"device_level":              {"1"},
		"need_all_video_definition": {"1"},
		"need_mp4_align":            {"0"},
		"use_os_player":             {"0"},
		"video_platform":            {"1024"},
		"source":                    {"0"},
		"from_video_id":             {""},
		"channel":                   {"update_64"},
		"device_type":               {"25053RT47C"},
		"os_version":                {"16"},
	}
}

func hongguoVideoTabPairs(videoID string) [][2]string {
	return [][2]string{
		{"video_id", videoID},
		{"video_id_type", "0"},
		{"device_level", "1"},
		{"need_all_video_definition", "1"},
		{"need_mp4_align", "0"},
		{"use_os_player", "0"},
		{"video_platform", "1024"},
		{"source", "0"},
		{"from_video_id", ""},
	}
}

func (downloader *Downloader) resolveHongguoFallbackMedia(ctx context.Context, model map[string]any) (providerMedia, error) {
	endpoint := strings.TrimSpace(mapString(model, "fallback_api"))
	if endpoint == "" {
		if inner := nestedMap(model, "fallback_api"); len(inner) > 0 {
			endpoint = strings.TrimSpace(mapString(inner, "fallback_api", "url", "play_url"))
		}
	}
	if endpoint == "" || !isProviderHTTPMediaURL(endpoint) {
		return providerMedia{}, errors.New("红果 fallback_api 端點無效")
	}
	var lastErr error
	targets := []string{endpoint}
	for _, codec := range []string{"1", "3", "4"} {
		target := endpoint
		if parsed, parseErr := url.Parse(endpoint); parseErr == nil {
			query := parsed.Query()
			query.Set("codec_type", codec)
			parsed.RawQuery = query.Encode()
			target = parsed.String()
		}
		targets = append(targets, target)
	}
	for _, target := range targets {
		result, err := downloader.hongguoAppRequest(ctx, http.MethodGet, target, nil, nil)
		if err != nil {
			lastErr = err
			continue
		}
		for _, candidate := range []map[string]any{
			nestedMap(result, "data", "video_info"),
			nestedMap(result, "video_info"),
			nestedMap(result, "data"),
		} {
			if len(candidate) == 0 {
				continue
			}
			decryptHongguoFallbackVariants(candidate)
			media, selectErr := selectHongguoAppMedia(candidate)
			if selectErr == nil {
				fmt.Printf("[hongguoV5] fallback_api ok target=%s quality=%d\n", target, media.Quality)
				return media, nil
			}
			lastErr = selectErr
		}
	}
	if lastErr == nil {
		lastErr = errors.New("红果 fallback_api 無可用媒體")
	}
	return providerMedia{}, lastErr
}

func decryptHongguoFallbackVariants(data map[string]any) {
	decrypt := func(row map[string]any) {
		keySeed := strings.TrimSpace(mapString(row, "key_seed"))
		if keySeed == "" {
			return
		}
		for _, key := range []string{"main_url", "backup_url_2"} {
			encoded := strings.TrimSpace(mapString(row, key))
			if encoded == "" || isProviderHTTPMediaURL(encoded) {
				continue
			}
			if plain, err := decryptHongguoFallbackURL(encoded, keySeed); err == nil {
				row[key] = plain
			}
		}
	}
	var walk func(value any, depth int)
	walk = func(value any, depth int) {
		if depth > 6 {
			return
		}
		switch current := value.(type) {
		case map[string]any:
			if encoded, ok := current["video_model"].(string); ok && strings.TrimSpace(encoded) != "" {
				if nested := decodeHongguoJSONText(strings.TrimSpace(encoded)); nested != nil {
					decrypt(nested)
					walk(nested, depth+1)
				}
			}
			for _, child := range current {
				walk(child, depth+1)
			}
		case []any:
			for _, child := range current {
				walk(child, depth+1)
			}
		}
	}
	walk(data, 0)
	if list, ok := data["video_list"].([]any); ok {
		for _, item := range list {
			if row, ok := item.(map[string]any); ok {
				decrypt(row)
			}
		}
		return
	}
	if rows, ok := data["video_list"].(map[string]any); ok {
		for _, item := range rows {
			if row, ok := item.(map[string]any); ok {
				decrypt(row)
			}
		}
	}
}

func decryptHongguoFallbackURL(encoded, keySeed string) (string, error) {
	key, err := base64.StdEncoding.DecodeString(keySeed)
	if err != nil {
		return "", err
	}
	raw, err := base64.StdEncoding.DecodeString(encoded)
	if err != nil {
		return "", err
	}
	if len(raw) <= 4 || raw[0] != 0xa8 || raw[1] != 0x00 || (len(raw)-4)%16 != 0 {
		return "", errors.New("红果 fallback URL 標頭異常")
	}
	sum := sha512.Sum512(key)
	salt, err := hexDecode(hongguoFallbackPlaySalt)
	if err != nil {
		return "", err
	}
	digest := sha512.Sum512(append(sum[:], salt...))
	block, err := aes.NewCipher(digest[:16])
	if err != nil {
		return "", err
	}
	cipher.NewCBCDecrypter(block, digest[16:32]).CryptBlocks(raw[4:], raw[4:])
	plain := raw[4:]
	if pad := int(plain[len(plain)-1]); pad > 0 && pad <= 16 && pad <= len(plain) {
		plain = plain[:len(plain)-pad]
	}
	address := strings.TrimSpace(string(plain))
	if !isProviderHTTPMediaURL(address) {
		return "", errors.New("红果 fallback URL 解密結果非 HTTP 地址")
	}
	return address, nil
}
