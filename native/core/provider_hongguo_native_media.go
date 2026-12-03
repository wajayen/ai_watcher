package core

import (
	"bytes"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"net/url"
	"sort"
	"strconv"
	"strings"
	"time"
)

func (downloader *Downloader) resolveHongguoPreloadMedia(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果视频 ID 无效")
	}
	query := url.Values{
		"klink_egdi": {"AAI29o4dI-eMiO73_SRSbZ_0By1v3fUSriNeu8-L951MoXhWT88pzj5B"},
		"iid":        {"3788260546453235"}, "device_id": {"538083340353620"},
		"ac": {"wifi"}, "channel": {"oppo_8662_64"}, "aid": {"8662"}, "app_name": {"novelread"},
		"version_code": {"71532"}, "version_name": {"7.1.5.32"}, "device_platform": {"android"}, "os": {"android"},
		"ssmix": {"a"}, "device_type": {"SM-N9860"}, "device_brand": {"Samsung"}, "language": {"zh"},
		"os_api": {"28"}, "os_version": {"9"}, "manifest_version_code": {"71532"}, "resolution": {"900*1600"},
		"dpi": {"320"}, "update_version_code": {"71532"}, "host_abi": {"arm64-v8a"}, "dragon_device_type": {"pad"},
		"pv_player": {"71532"}, "compliance_status": {"0"}, "need_personal_recommend": {"1"},
		"player_so_load": {"1"}, "is_android_pad_screen": {"0"},
	}
	body, err := json.Marshal(map[string]any{
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 3, "disable_digg_stat": false,
			"need_all_video_definition": true, "need_mp4_align": false, "use_os_player": false,
			"use_server_dns": false, "video_platform": 1024,
		},
		"dr_scene": "preload", "mixed_video_id_map": map[string][]string{"1004": {videoID}},
	})
	if err != nil {
		return providerMedia{}, err
	}
	var lastErr error
	for _, host := range hongguoPreloadHosts {
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, host+"/novel/player/multi_video_model/preload/v1?"+query.Encode(), bytes.NewReader(body))
		if err != nil {
			return providerMedia{}, err
		}
		request.Header.Set("User-Agent", hongguoPreloadUserAgent)
		request.Header.Set("Referer", "https://novelquickapp.com/")
		request.Header.Set("Content-Type", "application/json")
		request.Header.Set("Accept", "application/json")
		response, err := downloader.doCatalogRequestWithTimeout(request, 15*time.Second)
		if err != nil {
			lastErr = err
			if ctx.Err() != nil {
				return providerMedia{}, ctx.Err()
			}
			continue
		}
		content, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
		response.Body.Close()
		if readErr != nil {
			lastErr = readErr
			continue
		}
		if response.StatusCode != http.StatusOK {
			lastErr = fmt.Errorf("红果 App 预热接口 HTTP %d", response.StatusCode)
			continue
		}
		if len(content) == 0 {
			lastErr = errors.New("红果 App 预热接口返回空数据")
			downloader.recordDiagnostic(diagnosticEvent{Event: "hongguo.preload_empty_response", Level: "warning", Source: sourceHongguo,
				Host: request.URL.Hostname(), HTTPStatus: response.StatusCode, ResponseType: truncate(response.Header.Get("Content-Type"), 128),
				Message: "红果 App 预热接口返回空 response body，正在尝试其他 API 镜像"})
			continue
		}
		if len(content) > providerMaxBodyBytes {
			return providerMedia{}, errors.New("红果 App 预热接口未返回有效数据")
		}
		var result map[string]any
		decoder := json.NewDecoder(bytes.NewReader(content))
		decoder.UseNumber()
		if err := decoder.Decode(&result); err != nil || result == nil {
			lastErr = errors.New("红果 App 预热接口返回格式异常")
			continue
		}
		code := firstNonEmpty(mapString(result, "code", "Code", "status_code"), mapString(nestedMap(result, "BaseResp"), "StatusCode"))
		if code != "" && code != "0" {
			lastErr = fmt.Errorf("红果 App 预热接口暂不可用（%s）", truncate(code, 20))
			continue
		}
		entry := nestedMap(result, "data", videoID)
		model, _ := entry["video_model"].(map[string]any)
		if encoded, ok := entry["video_model"].(string); ok {
			if err := json.Unmarshal([]byte(encoded), &model); err != nil {
				lastErr = errors.New("红果 App 预热播放信息格式异常")
				continue
			}
		}
		media, err := selectHongguoAppMedia(model)
		if err != nil {
			lastErr = err
			continue
		}
		return media, nil
	}
	return providerMedia{}, lastErr
}

func (downloader *Downloader) resolveHongguoAppMedia(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果视频 ID 无效")
	}
	payload := map[string]any{
		"video_id": videoID, "content_type": 1,
		"biz_param": map[string]any{"need_all_video_definition": true, "video_platform": 3},
	}
	result, err := downloader.hongguoAppRequest(ctx, http.MethodPost, "/novel/player/video_model/v1/", nil, payload)
	if err != nil {
		return providerMedia{}, err
	}
	data := nestedMap(result, "data")
	model, _ := data["video_model"].(map[string]any)
	if encoded, ok := data["video_model"].(string); ok {
		decoder := json.NewDecoder(strings.NewReader(encoded))
		decoder.UseNumber()
		if err := decoder.Decode(&model); err != nil {
			return providerMedia{}, errors.New("红果 App 播放信息格式异常")
		}
	}
	return selectHongguoAppMedia(model)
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
