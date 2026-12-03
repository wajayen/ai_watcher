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
	"strconv"
	"strings"
	"time"

	"duanjuapp/native/core/hongguosign"
	"github.com/beilunyang/openhongguo/sdk"
	"github.com/beilunyang/openhongguo/sdk/model"
)

func (downloader *Downloader) resolveHongguoSignedVideoTab(ctx context.Context, videoID string) (providerMedia, error) {
	if !hongguoNumericID.MatchString(videoID) {
		return providerMedia{}, errors.New("红果视频 ID 无效")
	}
	profile, err := downloader.hongguoPreloadProfile(ctx)
	if err != nil {
		return providerMedia{}, fmt.Errorf("匿名播放身份准备失败: %w", err)
	}
	device := model.DefaultDevice
	if profile.Device != nil {
		device = profile.Device.OrDefault()
	}
	version := hongguoPreloadVersionCode
	kind, pad := hongguoVideoTabDeviceType(device), hongguoVideoTabPadFlag(device)
	pairs := [][2]string{
		{"device_platform", "android"}, {"os", "android"}, {"ssmix", "a"}, {"_rticket", ""},
		{"cdid", profile.CDID}, {"channel", device.Channel}, {"aid", "8662"}, {"app_name", "novelread"},
		{"version_code", version}, {"version_name", hongguoPreloadVersionName}, {"manifest_version_code", version},
		{"update_version_code", version}, {"resolution", device.Resolution}, {"dpi", strconv.Itoa(device.DPI)},
		{"device_type", device.Model}, {"device_brand", device.Brand}, {"language", "zh"},
		{"os_api", strconv.Itoa(device.OSAPI)}, {"os_version", device.OSVersion}, {"ac", "wifi"},
		{"host_abi", "arm64-v8a"}, {"dragon_device_type", kind}, {"pv_player", version},
		{"compliance_status", "0"}, {"need_personal_recommend", "1"}, {"player_so_load", "1"},
		{"is_android_pad_screen", pad}, {"iid", profile.InstallID}, {"device_id", profile.DeviceID},
		{"video_id", videoID}, {"video_id_type", "0"}, {"device_level", "1"},
		{"need_all_video_definition", "1"}, {"need_mp4_align", "0"}, {"use_os_player", "0"},
		{"video_platform", "1024"}, {"source", "0"}, {"from_video_id", ""},
	}
	var attempts []string
	for _, base := range hongguoPreloadHosts {
		if err := ctx.Err(); err != nil {
			return providerMedia{}, err
		}
		host, parseErr := url.Parse(base)
		if parseErr != nil {
			continue
		}
		now := time.Now()
		query, headers, signErr := hongguosign.NewPlaybackV5Signer(now.UnixMilli()).Sign(pairs, now.UnixMilli(), nil, nil)
		if signErr != nil {
			return providerMedia{}, fmt.Errorf("紅果 video_tab V5 簽章失敗: %w", signErr)
		}
		endpoint := strings.TrimRight(base, "/") + "/reading/bookapi/video_tab/multi_video_model/v1/?" + query
		request, requestErr := http.NewRequestWithContext(ctx, http.MethodGet, endpoint, nil)
		if requestErr != nil {
			return providerMedia{}, errors.New("紅果 video_tab 請求建立失敗")
		}
		request.Header.Set("User-Agent", fmt.Sprintf("com.phoenix.read/%s (Linux; U; Android %s; zh_CN; %s; Build/%s; Cronet/TTNetVersion:8d40f833 2026-03-03 QuicVersion:21ac1950 2025-11-18)", version, device.OSVersion, device.Model, device.Build))
		request.Header.Set("Accept", "application/json; charset=utf-8")
		request.Header.Set("X-XS-From-Web", "0")
		request.Header.Set("Sdk-Version", "2")
		request.Header.Set("X-SS-DP", "8662")
		request.Header.Set("LC", "101")
		request.Header.Set("X-SS-Req-Ticket", strconv.FormatInt(now.UnixMilli(), 10))
		request.Header.Set("Referer", "https://novel.snssdk.com/")
		for name, value := range headers {
			request.Header.Set(name, value)
		}
		if cookie := hongguoGuestProfileCookie(profile); cookie != "" {
			request.Header.Set("Cookie", cookie)
		}
		response, requestErr := downloader.doCatalogRequestWithTimeout(request, 12*time.Second)
		if requestErr != nil {
			if ctx.Err() != nil {
				return providerMedia{}, ctx.Err()
			}
			attempts = append(attempts, host.Host+": request failed")
			continue
		}
		body, readErr := io.ReadAll(io.LimitReader(response.Body, providerMaxBodyBytes+1))
		response.Body.Close()
		if readErr != nil {
			attempts = append(attempts, host.Host+": response read failed")
			continue
		}
		if response.StatusCode != http.StatusOK {
			attempts = append(attempts, fmt.Sprintf("%s: HTTP %d", host.Host, response.StatusCode))
			if response.StatusCode == http.StatusTooManyRequests || response.Header.Get("Retry-After") != "" {
				break
			}
			continue
		}
		if len(body) == 0 {
			attempts = append(attempts, host.Host+": HTTP 200 empty body")
			downloader.recordDiagnostic(diagnosticEvent{
				Event: "hongguo.video_tab_empty_response", Level: "warning", Source: sourceHongguo,
				Host: host.Hostname(), HTTPStatus: response.StatusCode, ResponseType: truncate(response.Header.Get("Content-Type"), 128),
				Message: "紅果 V5 簽章 video_tab 接口返回空 response body",
			})
			continue
		}
		if len(body) > providerMaxBodyBytes {
			return providerMedia{}, errors.New("紅果 video_tab 回應超過解析限制")
		}
		var result map[string]any
		decoder := json.NewDecoder(bytes.NewReader(body))
		decoder.UseNumber()
		if err := decoder.Decode(&result); err != nil || result == nil {
			attempts = append(attempts, host.Host+": malformed JSON response")
			continue
		}
		if code := firstNonEmpty(mapString(result, "code", "Code"), mapString(nestedMap(result, "BaseResp"), "StatusCode")); code != "" && code != "0" {
			attempts = append(attempts, host.Host+": API code "+truncate(code, 20))
			continue
		}
		data := nestedMap(result, "data")
		rows := nestedMap(data, "video_model_data")
		if len(rows) == 0 {
			rows = nestedMap(data, "1004")
		}
		if len(rows) == 0 {
			rows = data
		}
		entry := nestedMap(rows, videoID)
		modelData, _ := entry["video_model"].(map[string]any)
		if encoded, ok := entry["video_model"].(string); ok {
			if err := json.Unmarshal([]byte(encoded), &modelData); err != nil {
				attempts = append(attempts, host.Host+": invalid video model")
				continue
			}
		}
		if len(modelData) == 0 {
			attempts = append(attempts, host.Host+": requested episode missing from response")
			continue
		}
		media, selectErr := selectHongguoAppMedia(modelData)
		if selectErr != nil {
			attempts = append(attempts, host.Host+": "+selectErr.Error())
			continue
		}
		downloader.recordDiagnostic(diagnosticEvent{
			Event: "hongguo.video_tab_media_resolved", Level: "info", Source: sourceHongguo,
			Host: host.Hostname(), HTTPStatus: response.StatusCode, ResponseType: truncate(response.Header.Get("Content-Type"), 128),
			Message: "紅果未簽章 video_tab 接口已解析指定分集媒體",
		})
		return media, nil
	}
	if len(attempts) == 0 {
		return providerMedia{}, errors.New("紅果未簽章 video_tab 沒有可用播放節點")
	}
	return providerMedia{}, fmt.Errorf("%s", strings.Join(attempts, "; "))
}

func hongguoGuestProfileCookie(profile *sdk.DeviceProfile) string {
	if profile == nil || profile.TTReq == "" {
		return ""
	}
	parts := []string{
		"install_id=" + profile.InstallID,
		"ttreq=" + profile.TTReq,
		"store-region=" + profile.StoreRegion,
		"store-region-src=" + profile.StoreRegionSrc,
	}
	return strings.Join(parts, "; ")
}

func hongguoVideoTabDeviceType(device model.Device) string {
	if device.Pad {
		return "pad"
	}
	return "phone"
}

func hongguoVideoTabPadFlag(device model.Device) string {
	if device.Pad {
		return "1"
	}
	return "0"
}
