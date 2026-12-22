package core

import (
	"context"
	"crypto/aes"
	"crypto/cipher"
	"crypto/sha256"
	"encoding/base64"
	"encoding/json"
	"errors"
	"fmt"
	"net/http"
	"net/url"
	"strconv"
	"strings"
	"sync"
	"time"
)

// 彈彈PLAY 彈幕來源（api.dandanplay.net 開放平台，2026-06 起全接口簽名認證）。
// 憑證沿用 ZViewer 公開密文，運行時以 AES-256-CBC 解密，明文不進倉庫。
const (
	dandanAPIBase = "https://api.dandanplay.net"
	// UA 照抄 ZViewer 的原始筆誤版本（Chrome/537.0.0.0），不要修正：
	// 請求頭變化可能影響對方風控判定。
	dandanUserAgent = "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/537.0.0.0 Safari/537.36"
	dandanTimeout   = 10 * time.Second

	dandanCipherAppID     = "95s9nfJw9/YvPyAQWqCRAw=="
	dandanCipherAppSecret = "yYjKsgNaZKOAezPpT4aXfvTY2rTcwjt3OfbthKzFNBw6VBJ5x8lm+sXeX4lapT6M"
	dandanKeyMaterial     = "dandanplayopenplatform2026"
	dandanIVMaterial      = "zviewerservice"
)

var (
	dandanOnce       sync.Once
	dandanAppID      string
	dandanAppSecret  string
	dandanCredential error
)

func loadDandanCredentials() (string, string, error) {
	dandanOnce.Do(func() {
		appID, err := decryptDandanSecret(dandanCipherAppID)
		if err != nil {
			dandanCredential = fmt.Errorf("彈彈PLAY 憑證解密失敗: %w", err)
			return
		}
		secret, err := decryptDandanSecret(dandanCipherAppSecret)
		if err != nil {
			dandanCredential = fmt.Errorf("彈彈PLAY 憑證解密失敗: %w", err)
			return
		}
		dandanAppID, dandanAppSecret = appID, secret
	})
	return dandanAppID, dandanAppSecret, dandanCredential
}

func decryptDandanSecret(cipherTextBase64 string) (string, error) {
	keySum := sha256.Sum256([]byte(dandanKeyMaterial))
	ivSum := sha256.Sum256([]byte(dandanIVMaterial))
	block, err := aes.NewCipher(keySum[:])
	if err != nil {
		return "", err
	}
	payload, err := base64.StdEncoding.DecodeString(cipherTextBase64)
	if err != nil || len(payload) == 0 || len(payload)%aes.BlockSize != 0 {
		return "", errors.New("彈彈PLAY 憑證密文無效")
	}
	plain := make([]byte, len(payload))
	cipher.NewCBCDecrypter(block, ivSum[:aes.BlockSize]).CryptBlocks(plain, payload)
	padding := int(plain[len(plain)-1])
	if padding == 0 || padding > aes.BlockSize || padding > len(plain) {
		return "", errors.New("彈彈PLAY 憑證填充不合法")
	}
	for _, value := range plain[len(plain)-padding:] {
		if int(value) != padding {
			return "", errors.New("彈彈PLAY 憑證填充不合法")
		}
	}
	return string(plain[:len(plain)-padding]), nil
}

func dandanSignature(appID, appSecret, timestamp, path string) string {
	sum := sha256.Sum256([]byte(appID + timestamp + path + appSecret))
	return base64.StdEncoding.EncodeToString(sum[:])
}

func (d *Downloader) dandanGet(ctx context.Context, path string, params map[string]string) (map[string]any, error) {
	appID, appSecret, err := loadDandanCredentials()
	if err != nil {
		return nil, err
	}
	target := dandanAPIBase + path
	if len(params) > 0 {
		values := url.Values{}
		for key, value := range params {
			values.Set(key, value)
		}
		target += "?" + values.Encode()
	}
	timestamp := strconv.FormatInt(time.Now().Unix(), 10)
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, target, nil)
	if err != nil {
		return nil, err
	}
	request.Header.Set("User-Agent", dandanUserAgent)
	request.Header.Set("Accept", "application/json")
	request.Header.Set("X-AppId", appID)
	request.Header.Set("X-Timestamp", timestamp)
	request.Header.Set("X-Signature", dandanSignature(appID, appSecret, timestamp, path))
	response, err := d.client.Do(request)
	if err != nil {
		return nil, fmt.Errorf("彈彈PLAY 請求失敗：%w", err)
	}
	defer response.Body.Close()
	if response.StatusCode == 401 || response.StatusCode == 403 {
		return nil, fmt.Errorf("彈彈PLAY 認證失敗 [HTTP %d]", response.StatusCode)
	}
	if response.StatusCode != http.StatusOK {
		return nil, fmt.Errorf("彈彈PLAY 請求失敗 [HTTP %d]", response.StatusCode)
	}
	var payload map[string]any
	if err := json.NewDecoder(response.Body).Decode(&payload); err != nil {
		return nil, fmt.Errorf("彈彈PLAY 響應解析失敗：%w", err)
	}
	return payload, nil
}

// dandanMatchEpisode 依劇名與集數定位彈彈PLAY 集。集號以數值比對，
// 找不到精確集號時退回第一筆搜尋結果的首集。
func (d *Downloader) dandanMatchEpisode(ctx context.Context, title, episode string) (int64, error) {
	title = strings.TrimSpace(title)
	if title == "" {
		return 0, errors.New("劇名為空，無法比對彈彈PLAY")
	}
	search, err := d.dandanGet(ctx, "/api/v2/search/anime", map[string]string{"keyword": title})
	if err != nil {
		return 0, err
	}
	candidates, _ := search["animes"].([]any)
	var bangumiID string
	for _, item := range candidates {
		row, ok := item.(map[string]any)
		if !ok {
			continue
		}
		candidateTitle, _ := row["animeTitle"].(string)
		if strings.EqualFold(strings.TrimSpace(candidateTitle), title) {
			bangumiID, _ = row["bangumiId"].(string)
			break
		}
	}
	if bangumiID == "" && len(candidates) > 0 {
		if row, ok := candidates[0].(map[string]any); ok {
			bangumiID, _ = row["bangumiId"].(string)
		}
	}
	if bangumiID == "" || !hongguoNumericID.MatchString(bangumiID) {
		return 0, fmt.Errorf("彈彈PLAY 未收錄《%s》", title)
	}
	detail, err := d.dandanGet(ctx, "/api/v2/bangumi/"+bangumiID, nil)
	if err != nil {
		return 0, err
	}
	bangumi, _ := detail["bangumi"].(map[string]any)
	episodes, _ := bangumi["episodes"].([]any)
	wanted := strings.TrimSpace(episode)
	for _, item := range episodes {
		row, ok := item.(map[string]any)
		if !ok {
			continue
		}
		number, _ := row["episodeNumber"].(string)
		if strings.TrimSpace(number) == wanted {
			return dandanEpisodeID(row), nil
		}
	}
	if wanted != "" {
		if parsed, err := strconv.Atoi(wanted); err == nil {
			for _, item := range episodes {
				row, ok := item.(map[string]any)
				if !ok {
					continue
				}
				number, _ := row["episodeNumber"].(string)
				if parsedNumber, err := strconv.Atoi(strings.TrimSpace(number)); err == nil && parsedNumber == parsed {
					return dandanEpisodeID(row), nil
				}
			}
		}
	}
	if len(episodes) > 0 {
		if row, ok := episodes[0].(map[string]any); ok {
			return dandanEpisodeID(row), nil
		}
	}
	return 0, fmt.Errorf("彈彈PLAY《%s》沒有第 %s 集", title, wanted)
}

func dandanEpisodeID(row map[string]any) int64 {
	value, _ := row["episodeId"].(float64)
	return int64(value)
}

// dandanDanmakuPage 取單集全部彈幕並裁切到播放窗口。彈彈PLAY 一次回傳整集，
// 與紅果的分段續傳不同，nextMs 直接對齊窗口末端。
func (d *Downloader) dandanDanmakuPage(ctx context.Context, episodeID int64, start, duration int64) (hongguoDanmakuPage, error) {
	if episodeID <= 0 || start < 0 || duration <= start || duration > danmakuMaxDurationMS {
		return hongguoDanmakuPage{}, errors.New("彈彈PLAY 彈幕參數無效")
	}
	payload, err := d.dandanGet(ctx, "/api/v2/comment/"+strconv.FormatInt(episodeID, 10),
		map[string]string{"withRelated": "true", "chConvert": "0"})
	if err != nil {
		return hongguoDanmakuPage{}, err
	}
	rows, _ := payload["comments"].([]any)
	page := hongguoDanmakuPage{
		EpisodeID: strconv.FormatInt(episodeID, 10),
		StartMS:   start,
		NextMS:    duration,
		Source:    "dandanplay",
	}
	for _, item := range rows {
		row, ok := item.(map[string]any)
		if !ok {
			continue
		}
		text, _ := row["m"].(string)
		if strings.TrimSpace(text) == "" || len(page.Items) >= 90 {
			continue
		}
		var seconds float64
		if parts, ok := row["p"].(string); ok {
			fields := strings.Split(parts, ",")
			if len(fields) > 0 {
				if parsed, err := strconv.ParseFloat(strings.TrimSpace(fields[0]), 64); err == nil {
					seconds = parsed
				}
			}
		}
		timeMS := int64(seconds * 1000)
		if timeMS < start || timeMS >= duration {
			continue
		}
		id, _ := row["cid"].(float64)
		page.Items = append(page.Items, hongguoDanmakuItem{
			ID:     strconv.FormatInt(int64(id), 10),
			Text:   strings.Join(strings.Split(strings.TrimSpace(text), "\n"), " "),
			TimeMS: timeMS,
		})
	}
	if total, ok := payload["count"].(float64); ok {
		page.Total = int64(total)
	}
	return page, nil
}

