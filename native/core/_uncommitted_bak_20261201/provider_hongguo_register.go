package core

// 红果（番茄）免费短剧 App 设备匿名注册（device_register）。
//
// 根因（2026-12-01 定位）：hongguoClient() 用 newHongguoDeviceID() 随机生成
// device_id/install_id，从未在服务端注册。HGTV 文档实测：未注册设备 → App 搜索回
// 0 字节、播放回 101000、分集详情回空 body。这是红果站源第二集起全部无法播放的根因。
//
// 治本：实现匿名 device_register（无需账号/密码/短信，注册请求连签名头都不带），把
// 服务端下发的 {device_id, install_id} + Cookie 灌进 hongguoAppClient.state，之后
// 所有 App 请求（catalog / video_detail / search / 播放）都走已注册身份。
//
// 协议与 ttEncrypt 算法照 HGTV (sandeli/HGTV) android/core/.../DeviceRegister.kt。
// 三个坑已内建：①body 必须原始二进制（非 base64）②os_version 必须是字符串"12"而非
// 数字 ③响应可能是 gzip/brotli，不手动设 accept-encoding。

import (
	"bytes"
	"compress/gzip"
	"crypto/aes"
	"crypto/cipher"
	"crypto/rand"
	"crypto/sha512"
	"encoding/hex"
	"encoding/json"
	"fmt"
	"io"
	"net/http"
	"strconv"
	"strings"
	"time"
)

const hongguoRegisterURL = "https://log5-applog-lf.fqnovel.com/service/2/device_register/?tt_data=a&cronet_version=8d40f833_2026-03-03&ttnet_version=4.2.243.31-douyin&use_store_region_cookie=1"

// hongguoRegisterSaltHex 是 ttEncrypt 的 KDF 盐（libEncryptor.so 魔数常量，Hex 64 字节）。
const hongguoRegisterSaltHex = "4dd4c2e6b83162090e52b3c7a6733ba41cb2462b829ab58a196b39db57177524f49baf7f08e8d68d26a72e37c1a95a2f1f05a51892aef2949732b62a38aadd58"

var hongguoTTEncryptMagic = []byte{0x74, 0x63, 0x05, 0x10, 0x00, 0x00}

// hongguoRegisterResult 保存一次注册结果。
type hongguoRegisterResult struct {
	DeviceID  string
	InstallID string
	Cookie    string
	Err       error
}

// ensureHongguoRegistered 在 hongguoClient 上做 lazy 一次性注册（并发收敛）。
// 注册成功就把身份/Cookie 灌回 client.state，之后所有 App 请求走已注册身份。
// 失败则保持随机身份（与现状相同），仅记录，不退栈不 panic。
func (client *hongguoAppClient) ensureHongguoRegistered() {
	client.regOnce.Do(func() {
		result := registerHongguoDeviceOnce()
		client.mu.Lock()
		defer client.mu.Unlock()
		if result.Err != nil {
			client.regResult = result
			return
		}
		client.state.DeviceID = result.DeviceID
		client.state.InstallID = result.InstallID
		client.regResult = result
	})
}

// hongguoCookieHeader 回 client 已注册 Cookie（若无则空串）。
func (client *hongguoAppClient) hongguoCookieHeader() string {
	client.mu.Lock()
	defer client.mu.Unlock()
	if client.regResult != nil {
		return client.regResult.Cookie
	}
	return ""
}

// registerHongguoDeviceOnce 真正打一次 device_register。
func registerHongguoDeviceOnce() *hongguoRegisterResult {
	now := time.Now().UnixMilli()
	payload, err := hongguoRegisterPayload(now)
	if err != nil {
		return &hongguoRegisterResult{Err: err}
	}
	req, err := http.NewRequest(http.MethodPost, hongguoRegisterURL, bytes.NewReader(payload))
	if err != nil {
		return &hongguoRegisterResult{Err: err}
	}
	req.Header.Set("User-Agent", hongguoAppUserAgent)
	req.Header.Set("Content-Type", "application/x-www-form-urlencoded")
	// 不要手动设 Accept-Encoding：由 transport 决定并自动解压 gzip/br
	resp, err := http.DefaultClient.Do(req) // 注册走独立通道，不占 catalog limiter
	if err != nil {
		return &hongguoRegisterResult{Err: fmt.Errorf("hongguo device_register 请求失败: %w", err)}
	}
	defer resp.Body.Close()
	body, _ := io.ReadAll(io.LimitReader(resp.Body, 1<<20))

	var parsed struct {
		DeviceID      int64  `json:"device_id"`
		InstallID     int64  `json:"install_id"`
		DeviceToken   string `json:"device_token"`
		NewUser       int    `json:"new_user"`
		StatusMessage string `json:"status_msg"`
		StatusCode    int    `json:"status_code"`
	}
	_ = json.Unmarshal(body, &parsed)

	res := &hongguoRegisterResult{}
	if parsed.DeviceID == 0 || parsed.InstallID == 0 {
		res.Err = fmt.Errorf("hongguo device_register 拒绝: device_id=%d install_id=%d status=%d %s",
			parsed.DeviceID, parsed.InstallID, parsed.StatusCode, parsed.StatusMessage)
		return res
	}
	res.DeviceID = strconv.FormatInt(parsed.DeviceID, 10)
	res.InstallID = strconv.FormatInt(parsed.InstallID, 10)
	if cookies := resp.Cookies(); len(cookies) > 0 {
		res.Cookie = joinHongguoCookie(cookies)
	}
	return res
}

func joinHongguoCookie(cookies []*http.Cookie) string {
	var parts []string
	for _, c := range cookies {
		parts = append(parts, c.Name+"="+c.Value)
	}
	return strings.Join(parts, "; ")
}

// hongguoRegisterPayload 组注册 JSON（不带 install_id/device_id，由服务端下发），
// 回传 ttEncrypt(gzip(JSON))。
func hongguoRegisterPayload(now int64) ([]byte, error) {
	header := map[string]any{
		"display_name":           "红果免费短剧",
		"update_version_code":    73932,
		"manifest_version_code":  73932,
		"app_version_minor":      "7.3.9.32",
		"aid":                    8662,
		"channel":                "69310258a",
		"package":                "com.phoenix.read",
		"app_version":            "7.3.9.32",
		"version_code":           73932,
		"sdk_version":            "3.7.0-rc.34-fanqie-xiaoshuo",
		"sdk_target_version":     29,
		"git_hash":               "3a88f4e",
		"os":                     "Android",
		"os_version":             "12", // 必须字符串：写数字服务端回 device_id=0
		"os_api":                 32,
		"device_model":           "AOSP on Intel Platform",
		"device_brand":           "SAMSUNG",
		"device_manufacturer":    "Intel",
		"cpu_abi":                "arm64-v8a",
		"release_build":          "b5e187f",
		"density_dpi":            360,
		"display_density":        "mdpi",
		"resolution":             "1440x2560",
		"language":               "zh",
		"timezone":               8,
		"access":                 "wifi",
		"not_request_sender":     0,
		"carrier":                "CHINA MOBILE",
		"mcc_mnc":                "46000",
		"rom":                    "eng.root.20231116.160340",
		"rom_version":            "W528JS release-keys",
		"cdid":                   newHongguoUUID(),
		"sig_hash":               "56a962410c494bbaf0b58dba20cae56f",
		"openudid":               newHongguoHexToken(16),
		"clientudid":             newHongguoUUID(),
		"ipv6_list":              []any{},
		"region":                 "CN",
		"tz_name":                "Asia/Shanghai",
		"tz_offset":              28800,
		"sim_region":             "cn",
		"sim_serial_number":      []any{},
		"oaid_may_support":       false,
		"req_id":                 newHongguoUUID(),
		"device_platform":        "android",
		"custom":                 map[string]any{"account_region_src": "fallback", "host_bit": 64, "account_region": "cn", "dragon_device_type": "pad"},
		"pre_installed_channel":  "",
		"apk_first_install_time": now,
		"is_system_app":          0,
		"sdk_flavor":             "china",
		"guest_mode":             0,
	}
	root := map[string]any{
		"magic_tag": "ss_app_log",
		"header":    header,
		"_gen_time": now,
	}
	raw, err := json.Marshal(root)
	if err != nil {
		return nil, err
	}
	var gzBuf bytes.Buffer
	gzw := gzip.NewWriter(&gzBuf)
	if _, err := gzw.Write(raw); err != nil {
		return nil, err
	}
	if err := gzw.Close(); err != nil {
		return nil, err
	}
	return hongguoTTEncrypt(gzBuf.Bytes())
}

// hongguoTTEncrypt: MAGIC || rnd[32] || AES-128-CBC(key,iv, PKCS7(SHA512(data)||data))
// 其中 key || iv = SHA512(SHA512(rnd) + KDF_SALT) 前 32 字节（key[0:16], iv[16:32]）。
func hongguoTTEncrypt(data []byte) ([]byte, error) {
	rnd := make([]byte, 32)
	if _, err := rand.Read(rnd); err != nil {
		return nil, err
	}
	salt, err := hex.DecodeString(hongguoRegisterSaltHex)
	if err != nil {
		return nil, err
	}
	sum1 := sha512Sum(rnd)
	kdfSrc := append(sum1[:], salt...)
	derived := sha512Sum(kdfSrc)

	digest := sha512Sum(data)
	body := append(digest[:], data...)
	padding := 16 - (len(body) % 16)
	body = append(body, bytes.Repeat([]byte{byte(padding)}, padding)...)

	block, err := aes.NewCipher(derived[:16])
	if err != nil {
		return nil, err
	}
	enc := make([]byte, len(body))
	cipher.NewCBCEncrypter(block, derived[16:32]).CryptBlocks(enc, body)

	out := make([]byte, 0, len(hongguoTTEncryptMagic)+len(rnd)+len(enc))
	out = append(out, hongguoTTEncryptMagic...)
	out = append(out, rnd...)
	out = append(out, enc...)
	return out, nil
}

// sha512Sum 回 [64]byte 的 SHA-512。
func sha512Sum(b []byte) [64]byte {
	return sha512.Sum512(b)
}

// newHongguoUUID 生成 32 位十六进制伪 UUID（无连字符），用于 cdid/clientudid/req_id。
func newHongguoUUID() string {
	var buf [16]byte
	if _, err := rand.Read(buf[:]); err != nil {
		return strconv.FormatInt(time.Now().UnixNano(), 16)
	}
	buf[6] = (buf[6] & 0x0f) | 0x40
	buf[8] = (buf[8] & 0x3f) | 0x80
	return hex.EncodeToString(buf[:])
}

// newHongguoHexToken 生成 n 字节随机十六进制字符串（用于 openudid 等）。
func newHongguoHexToken(n int) string {
	if n <= 0 {
		n = 8
	}
	buf := make([]byte, n)
	if _, err := rand.Read(buf); err != nil {
		return strconv.FormatInt(time.Now().UnixNano(), 16)[:n*2]
	}
	return hex.EncodeToString(buf)
}