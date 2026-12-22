package core

import (
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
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
		{base: hongguoAppBaseURL, path: "/novel/player/video_model/v1/", versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
		{base: hongguoAppBaseURL, path: "/novel/player/multi_video_model/player/v1", versionCode: "74332", versionName: "7.4.3.32", payload: modelPayload},
		{base: hongguoAppFallbackBaseURL, path: "/novel/player/multi_video_model/player/v1", versionCode: "74332", versionName: "7.4.3.32", payload: modelPayload},
		{base: hongguoAppBaseURL, path: "/reading/bookapi/video_tab/multi_video_model/v1/", versionCode: "74332", versionName: "7.4.3.32", payload: modelPayload},
		{base: "https://api5-normal-sinfonlinec.fqnovel.com", path: "/novel/player/video_model/v1/", versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
		{base: "https://reading.snssdk.com", path: "/novel/player/multi_video_model/preload/v1", versionCode: "74532", versionName: "7.4.5.32", payload: preloadPayload},
		{base: hongguoAppBaseURL, path: "/novel/player/multi_video_model/v1/", versionCode: "73532", versionName: "7.3.5.32", payload: legacyPayload},
	}
	var lastErr error
	for _, route := range routes {
		result, err := downloader.hongguoAppRequest(ctx, http.MethodPost, route.path, nil, route.payload, hongguoAppRouteOverride{base: route.base, versionCode: route.versionCode, versionName: route.versionName})
		if err != nil {
			lastErr = err
			continue
		}
		model, ok := findHongguoVideoModel(result)
		if !ok {
			lastErr = errors.New("红果 App 接口未返回播放信息")
			continue
		}
		media, err := selectHongguoAppMedia(model)
		if err == nil {
			return media, nil
		}
		lastErr = err
	}
	return providerMedia{}, lastErr
}

type hongguoAppRoute struct {
	base        string
	path        string
	versionCode string
	versionName string
	payload     map[string]any
}

func hongguoAppModelPayload(videoID, contentType string) map[string]any {
	return map[string]any{
		"video_id": videoID, "content_type": contentType,
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 3, "disable_digg_stat": false,
			"need_all_video_definition": true, "need_mp4_align": false,
			"use_os_player": false, "use_server_dns": false, "video_platform": 1024,
		},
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

func findHongguoVideoModel(result map[string]any) (map[string]any, bool) {
	var found map[string]any
	var walk func(value any, depth int) bool
	walk = func(value any, depth int) bool {
		if depth > 6 || found != nil {
			return false
		}
		switch current := value.(type) {
		case map[string]any:
			if nested, ok := current["video_model"].(map[string]any); ok && len(nested) > 0 {
				found = nested
				return true
			}
			if encoded, ok := current["video_model"].(string); ok && strings.TrimSpace(encoded) != "" {
				decoder := json.NewDecoder(strings.NewReader(encoded))
				decoder.UseNumber()
				if err := decoder.Decode(&found); err == nil && found != nil {
					return true
				}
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
	return found, walk(result, 0)
}

func selectHongguoAppMedia(model map[string]any) (providerMedia, error) {
	variants := anyList(model["video_list"])
	if rows, ok := model["video_list"].(map[string]any); ok && len(variants) == 0 {
		keys := make([]string, 0, len(rows))
		for key := range rows {
			keys = append(keys, key)
		}
		sort.Strings(keys)
		for _, key := range keys {
			variants = append(variants, rows[key])
		}
	}
	duration, _ := strconv.ParseFloat(mapString(model, "video_duration", "duration"), 64)
	var keyErr error
	type scoredMedia struct {
		media providerMedia
		score int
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
		quality := height * 10
		if codec == "h264" || codec == "avc1" {
			quality++
		}
		for _, address := range addresses {
			media.URL = address
			choices = append(choices, scoredMedia{media: media, score: quality})
		}
	}
	if len(choices) > 0 {
		sort.SliceStable(choices, func(i, j int) bool { return choices[i].score > choices[j].score })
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
