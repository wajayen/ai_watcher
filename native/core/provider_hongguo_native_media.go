package core

import (
	"bytes"
	"compress/gzip"
	"context"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/http"
	"os"
	"path/filepath"
	"sort"
	"strconv"
	"strings"
	"time"

	"duanjuapp/native/core/hongguosign"
	"github.com/beilunyang/openhongguo/sdk"
	"github.com/beilunyang/openhongguo/sdk/model"
)

const hongguoPreloadVersionCode = "74532"
const hongguoPreloadVersionName = "7.4.5.32"

var errHongguoPreloadEmpty = errors.New("紅果 App 預熱主機全部回傳空資料")

func (downloader *Downloader) resolveHongguoPreloadMedia(ctx context.Context, videoID string) (providerMedia, error) {
	media, err := downloader.resolveHongguoPreloadMediaOnce(ctx, videoID)
	if err == nil || !errors.Is(err, errHongguoPreloadEmpty) {
		return media, err
	}
	if ctx.Err() != nil {
		return providerMedia{}, ctx.Err()
	}
	client, err := downloader.openhgLazy()
	if err != nil {
		return providerMedia{}, err
	}
	downloader.openhgMu.Lock()
	resetErr := client.ResetDevice(ctx)
	downloader.openhgMu.Unlock()
	if resetErr != nil {
		return providerMedia{}, fmt.Errorf("紅果匿名身份更新失敗: %w", resetErr)
	}
	downloader.recordDiagnostic(diagnosticEvent{Event: "hongguo.preload_identity_retry", Level: "warning", Source: sourceHongguo,
		Message: "全部預熱主機返回空 body，已重新註冊匿名裝置並重試一次"})
	return downloader.resolveHongguoPreloadMediaOnce(ctx, videoID)
}

func (downloader *Downloader) resolveHongguoPreloadMediaOnce(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果视频 ID 无效")
	}
	profile, err := downloader.hongguoPreloadProfile(ctx)
	if err != nil {
		return providerMedia{}, fmt.Errorf("红果 App 预热身份准备失败: %w", err)
	}
	device := model.DefaultDevice
	if profile.Device != nil {
		device = profile.Device.OrDefault()
	}
	kind, pad := "phone", "0"
	if device.Pad {
		kind, pad = "pad", "1"
	}
	queryPairs := [][2]string{
		{"device_platform", "android"}, {"os", "android"}, {"ssmix", "a"}, {"_rticket", ""},
		{"cdid", profile.CDID}, {"channel", device.Channel}, {"aid", "8662"}, {"app_name", "novelread"},
		{"version_code", hongguoPreloadVersionCode}, {"version_name", hongguoPreloadVersionName},
		{"manifest_version_code", hongguoPreloadVersionCode}, {"update_version_code", hongguoPreloadVersionCode},
		{"resolution", device.Resolution}, {"dpi", strconv.Itoa(device.DPI)}, {"device_type", device.Model},
		{"device_brand", device.Brand}, {"language", "zh"}, {"os_api", strconv.Itoa(device.OSAPI)},
		{"os_version", device.OSVersion}, {"ac", "wifi"}, {"host_abi", "arm64-v8a"},
		{"dragon_device_type", kind}, {"pv_player", hongguoPreloadVersionCode}, {"compliance_status", "0"},
		{"need_personal_recommend", "1"}, {"player_so_load", "1"}, {"is_android_pad_screen", pad},
		{"iid", profile.InstallID}, {"device_id", profile.DeviceID},
	}
	plainBody, err := json.Marshal(map[string]any{
		"biz_param": map[string]any{
			"detail_page_version": 0, "device_level": 2, "disable_digg_stat": false,
			"disable_video_relate_book": false, "need_all_video_definition": true,
			"need_mp4_align": false, "use_os_player": false, "use_server_dns": false,
			"video_platform": 1024,
		},
		"dr_scene": "preload", "mixed_video_id_map": map[string][]string{"1004": {videoID}},
	})
	if err != nil {
		return providerMedia{}, err
	}
	var compressed bytes.Buffer
	writer := gzip.NewWriter(&compressed)
	if _, err := writer.Write(plainBody); err != nil {
		return providerMedia{}, err
	}
	if err := writer.Close(); err != nil {
		return providerMedia{}, err
	}
	body := compressed.Bytes()
	var attempts []string
	emptyResponses := 0
	for _, host := range hongguoPreloadHosts {
		now := time.Now()
		query, headers, err := hongguosign.NewPlaybackV5Signer(now.UnixMilli()).Sign(queryPairs, now.UnixMilli(), body, nil)
		if err != nil {
			return providerMedia{}, fmt.Errorf("红果 App 预热签章失败: %w", err)
		}
		request, err := http.NewRequestWithContext(ctx, http.MethodPost, host+"/novel/player/multi_video_model/preload/v1?"+query, bytes.NewReader(body))
		if err != nil {
			return providerMedia{}, err
		}
		request.Header.Set("User-Agent", fmt.Sprintf("com.phoenix.read/%s (Linux; U; Android %s; zh_CN; %s; Build/%s)", hongguoPreloadVersionCode, device.OSVersion, device.Model, device.Build))
		request.Header.Set("Referer", "https://novel.snssdk.com/")
		request.Header.Set("Accept", "application/json; charset=utf-8,application/x-protobuf")
		request.Header.Set("Content-Encoding", "gzip")
		request.Header.Set("X-XS-From-Web", "0")
		request.Header.Set("Sdk-Version", "2")
		for name, value := range headers {
			request.Header.Set(name, value)
		}
		response, err := downloader.doCatalogRequestWithTimeout(request, 15*time.Second)
		if err != nil {
			attempts = append(attempts, request.URL.Hostname()+": "+truncate(err.Error(), 180))
			if ctx.Err() != nil {
				return providerMedia{}, ctx.Err()
			}
			continue
		}
		content, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
		response.Body.Close()
		if readErr != nil {
			attempts = append(attempts, request.URL.Hostname()+": response read failed")
			continue
		}
		if response.StatusCode != http.StatusOK {
			attempts = append(attempts, fmt.Sprintf("%s: HTTP %d", request.URL.Hostname(), response.StatusCode))
			if response.StatusCode >= 400 && response.StatusCode < 500 {
				break
			}
			continue
		}
		if len(content) == 0 {
			emptyResponses++
			attempts = append(attempts, request.URL.Hostname()+": HTTP 200 empty body")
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
			attempts = append(attempts, request.URL.Hostname()+": malformed JSON response")
			continue
		}
		code := firstNonEmpty(mapString(result, "code", "Code", "status_code"), mapString(nestedMap(result, "BaseResp"), "StatusCode"))
		if code != "" && code != "0" {
			attempts = append(attempts, request.URL.Hostname()+": API code "+truncate(code, 20))
			continue
		}
		entry := nestedMap(result, "data", videoID)
		model, _ := entry["video_model"].(map[string]any)
		if encoded, ok := entry["video_model"].(string); ok {
			if err := json.Unmarshal([]byte(encoded), &model); err != nil {
				attempts = append(attempts, request.URL.Hostname()+": invalid video model")
				continue
			}
		}
		media, err := selectHongguoAppMedia(model)
		if err != nil {
			attempts = append(attempts, request.URL.Hostname()+": "+err.Error())
			continue
		}
		return media, nil
	}
	if emptyResponses == len(hongguoPreloadHosts) {
		return providerMedia{}, fmt.Errorf("%w（%s）", errHongguoPreloadEmpty, strings.Join(attempts, "; "))
	}
	return providerMedia{}, fmt.Errorf("红果 App 预热取流失败（%s）", strings.Join(attempts, "; "))
}

func (downloader *Downloader) hongguoPreloadProfile(ctx context.Context) (*sdk.DeviceProfile, error) {
	client, err := downloader.openhgLazy()
	if err != nil {
		return nil, err
	}
	downloader.openhgMu.Lock()
	defer downloader.openhgMu.Unlock()
	profilePath := filepath.Join(downloader.cfg.dataDir, "openhg-profile.json")
	profileVersionPath := filepath.Join(downloader.cfg.dataDir, "openhg-profile-playback-version")
	load := func() (*sdk.DeviceProfile, error) {
		data, readErr := os.ReadFile(profilePath)
		if readErr != nil {
			return nil, readErr
		}
		var current sdk.DeviceProfile
		if decodeErr := json.Unmarshal(data, &current); decodeErr != nil {
			return nil, decodeErr
		}
		return &current, nil
	}
	profile, err := load()
	valid := err == nil && profile != nil && hongguoNumericID.MatchString(profile.DeviceID) && hongguoNumericID.MatchString(profile.InstallID) && profile.CDID != ""
	deviceMatches := profile != nil && profile.Device != nil && profile.Device.Model == "25053RT47C" && profile.Device.Brand == "Redmi" && profile.Device.OSVersion == "16"
	registeredVersion, _ := os.ReadFile(profileVersionPath)
	versionMatches := strings.TrimSpace(string(registeredVersion)) == hongguoPreloadVersionName
	profileReset := !valid || !deviceMatches || !versionMatches
	if profileReset {
		if err := client.ResetDevice(ctx); err != nil {
			return nil, fmt.Errorf("匿名裝置註冊失敗: %w", err)
		}
		profile, err = load()
	}
	if err != nil || profile == nil || !hongguoNumericID.MatchString(profile.DeviceID) || !hongguoNumericID.MatchString(profile.InstallID) || profile.CDID == "" {
		return nil, errors.New("匿名裝置資料不完整")
	}
	if profileReset {
		if err := os.WriteFile(profileVersionPath, []byte(hongguoPreloadVersionName+"\n"), 0o600); err != nil {
			return nil, fmt.Errorf("匿名裝置版本狀態保存失敗: %w", err)
		}
	}
	return profile, nil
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
