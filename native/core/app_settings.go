package core

import (
	"encoding/json"
	"errors"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"time"
)

type nativeResourceSettings struct {
	DownloadOnlyUnmetered bool   `json:"downloadOnlyUnmetered"`
	DownloadOnlyCharging  bool   `json:"downloadOnlyCharging"`
	DownloadMinFreeMiB    int    `json:"downloadMinFreeMiB"`
	ProxyMode             string `json:"proxyMode"`
	ProxyURL              string `json:"proxyUrl"`
	CatalogConcurrency    int    `json:"catalogConcurrency"`
	CatalogIntervalMS     int    `json:"catalogIntervalMs"`
	DownloadConcurrency   int    `json:"downloadConcurrency"`
	DownloadBySource      bool   `json:"downloadBySource"`
	AllowHongguoFallback  bool   `json:"allowHongguoFallback"`
	HongguoCookie         string `json:"hongguoCookie"`
	OpenhgSignerURL       string `json:"openhgSignerURL"`
	OpenhgSignerToken     string `json:"openhgSignerToken"`
	AsrAPIURL             string `json:"asrApiURL"`
	AsrAPIKey              string `json:"asrApiKey"`
	AsrModel               string `json:"asrModel"`
	Warning               string `json:"warning,omitempty"`
	SystemProxyStatus     string `json:"systemProxyStatus,omitempty"`
}

func defaultResourceSettings() nativeResourceSettings {
	return nativeResourceSettings{
		DownloadMinFreeMiB: 256, ProxyMode: "auto", CatalogConcurrency: 3, CatalogIntervalMS: 250,
		DownloadConcurrency: 2, AllowHongguoFallback: true,
		AsrAPIURL: "https://api.openai.com/v1/audio/transcriptions", AsrModel: "whisper-1",
	}
}

func (settings nativeResourceSettings) validate() error {
	if len(settings.HongguoCookie) > 4096 || strings.ContainsAny(settings.HongguoCookie, "\r\n\t") {
		return errors.New("紅果登入 Cookie 無效：長度超過 4096 或含換行與定位字元")
	}
	if len(settings.OpenhgSignerURL) > 512 || len(settings.OpenhgSignerToken) > 256 ||
		strings.ContainsAny(settings.OpenhgSignerURL+settings.OpenhgSignerToken, "\r\n\t") {
		return errors.New("簽名服務位址或 Token 無效：長度過長或含換行字元")
	}
	if parsed, err := url.Parse(settings.OpenhgSignerURL); settings.OpenhgSignerURL != "" {
		if err != nil || parsed.Hostname() == "" || parsed.Scheme != "http" && parsed.Scheme != "https" {
			return errors.New("簽名服務位址必須是 HTTP 或 HTTPS 主機位址")
		}
	}
	if len(settings.AsrAPIURL) > 512 || len(settings.AsrAPIKey) > 512 || len(settings.AsrModel) > 128 ||
		strings.ContainsAny(settings.AsrAPIURL+settings.AsrAPIKey+settings.AsrModel, "\r\n\t") {
		return errors.New("AI 音軌辨識設定無效：長度過長或含換行字元")
	}
	if settings.AsrAPIURL != "" {
		if parsed, err := url.Parse(settings.AsrAPIURL); err != nil || parsed.Hostname() == "" ||
			(parsed.Scheme != "http" && parsed.Scheme != "https") {
			return errors.New("AI 音軌辨識服務位址必須是 HTTP 或 HTTPS 主機位址")
		}
	}
	if settings.CatalogConcurrency < 1 || settings.CatalogConcurrency > 6 ||
		settings.CatalogIntervalMS < 0 || settings.CatalogIntervalMS > 5000 ||
		settings.DownloadConcurrency < 1 || settings.DownloadConcurrency > 6 || settings.DownloadMinFreeMiB < 0 || settings.DownloadMinFreeMiB > 4096 {
		return errors.New("并发应为 1 至 6，请求间隔应为 0 至 5000 毫秒")
	}
	if settings.ProxyMode != "auto" && settings.ProxyMode != "direct" && settings.ProxyMode != "manual" {
		return errors.New("代理模式无效")
	}
	if settings.ProxyMode == "manual" || settings.ProxyURL != "" {
		if len(settings.ProxyURL) > 2048 {
			return errors.New("代理地址过长")
		}
		parsed, err := url.Parse(settings.ProxyURL)
		if err != nil || parsed.Hostname() == "" || parsed.Fragment != "" || parsed.RawQuery != "" ||
			(parsed.Path != "" && parsed.Path != "/") ||
			(parsed.Scheme != "http" && parsed.Scheme != "https" && parsed.Scheme != "socks5" && parsed.Scheme != "socks5h") {
			return errors.New("请输入有效的 HTTP、HTTPS 或 SOCKS5 代理地址")
		}
		if port := parsed.Port(); port != "" {
			number, err := strconv.Atoi(port)
			if err != nil || number < 1 || number > 65535 {
				return errors.New("代理端口无效")
			}
		}
	}
	return nil
}

type proxyRouter struct {
	mu             sync.RWMutex
	mode           string
	manual         *url.URL
	system         nativeSystemProxy
	systemRead     time.Time
	systemOverride bool
}

func (router *proxyRouter) proxy(request *http.Request) (*url.URL, error) {
	if request.URL.Hostname() == "127.0.0.1" || request.URL.Hostname() == "localhost" || request.URL.Hostname() == "::1" {
		return nil, nil
	}
	router.mu.RLock()
	mode, manual := router.mode, router.manual
	router.mu.RUnlock()
	switch mode {
	case "direct":
		return nil, nil
	case "manual":
		return manual, nil
	}
	return router.systemSettings().resolve(request)
}

func (engine *nativeEngine) loadResourceSettings() {
	settings := defaultResourceSettings()
	file := filepath.Join(engine.directory, "resource-settings.json")
	info, err := os.Stat(file)
	if err == nil {
		stored := defaultResourceSettings()
		if info.Mode().IsRegular() && info.Size() <= 16384 {
			if data, readErr := os.ReadFile(file); readErr == nil && json.Unmarshal(data, &stored) == nil && stored.validate() == nil {
				settings = stored
			} else {
				settings.Warning = "网络与下载设置无法读取，已使用默认值，请重新保存设置"
			}
		} else {
			settings.Warning = "网络与下载设置无效，已使用默认值，请重新保存设置"
		}
	} else if !os.IsNotExist(err) {
		settings.Warning = "网络与下载设置无法读取，已使用默认值，请重新保存设置"
	}
	engine.settings = settings
	engine.applyResourceSettings(settings)
}

func (engine *nativeEngine) resourceSettings() nativeResourceSettings {
	engine.settingsMu.Lock()
	defer engine.settingsMu.Unlock()
	if engine.settings.ProxyMode == "" {
		return defaultResourceSettings()
	}
	settings := engine.settings
	system := engine.downloader.proxyRouter.systemSettings()
	settings.SystemProxyStatus = "自动读取系统静态代理及环境变量"
	if system.PAC && system.HTTP == "" && system.HTTPS == "" {
		settings.SystemProxyStatus = "检测到系统自动代理脚本；请配置手动代理或选择直连"
	} else if system.HTTP != "" || system.HTTPS != "" {
		settings.SystemProxyStatus = "已读取系统静态代理"
	}
	return settings
}

func (engine *nativeEngine) applyResourceSettings(settings nativeResourceSettings) {
	router := engine.downloader.proxyRouter
	manual, _ := url.Parse(settings.ProxyURL)
	router.mu.Lock()
	router.mode, router.manual = settings.ProxyMode, manual
	router.mu.Unlock()
	limiter := engine.downloader.limiter
	limiter.mu.Lock()
	limiter.concurrency = settings.CatalogConcurrency
	limiter.interval = time.Duration(settings.CatalogIntervalMS) * time.Millisecond
	limiter.notifyLocked()
	limiter.mu.Unlock()
	if engine.downloads != nil {
		engine.downloads.mu.Lock()
		engine.downloads.concurrency = settings.DownloadConcurrency
		engine.downloads.bySource = settings.DownloadBySource
		engine.downloads.onlyUnmetered, engine.downloads.onlyCharging, engine.downloads.minFreeMiB = settings.DownloadOnlyUnmetered, settings.DownloadOnlyCharging, settings.DownloadMinFreeMiB
		engine.downloads.requestPolicyRefresh()
		engine.downloads.scheduleLocked()
		engine.downloads.mu.Unlock()
	}
	if engine.downloader.allowHongguoFallback != nil {
		engine.downloader.allowHongguoFallback.Store(settings.AllowHongguoFallback)
		engine.downloader.hongguoCookieMu.Lock()
		engine.downloader.hongguoCookie = strings.TrimSpace(settings.HongguoCookie)
		engine.downloader.hongguoCookieMu.Unlock()
		engine.downloader.openhgMu.Lock()
		engine.downloader.openhg.client = nil
		engine.downloader.openhgMu.Unlock()
		engine.downloader.openhgSignerMu.Lock()
		engine.downloader.openhgSignerURL = strings.TrimSpace(settings.OpenhgSignerURL)
		engine.downloader.openhgSignerToken = strings.TrimSpace(settings.OpenhgSignerToken)
		engine.downloader.openhgSignerMu.Unlock()
		engine.downloader.openhgMu.Lock()
		engine.downloader.openhg.client = nil
		engine.downloader.openhgMu.Unlock()
	}
}

func (engine *nativeEngine) saveResourceSettings(settings nativeResourceSettings) (nativeResourceSettings, error) {
	settings.ProxyURL = strings.TrimSpace(settings.ProxyURL)
	settings.Warning = ""
	settings.SystemProxyStatus = ""
	if err := settings.validate(); err != nil {
		return nativeResourceSettings{}, err
	}
	engine.settingsMu.Lock()
	defer engine.settingsMu.Unlock()
	data, err := json.Marshal(settings)
	if err == nil {
		err = nativeDownloadWrite(filepath.Join(engine.directory, "resource-settings.json"), data)
	}
	if err != nil {
		return nativeResourceSettings{}, errors.New("未能保存网络与下载设置，原设置保持不变")
	}
	engine.settings = settings
	engine.applyResourceSettings(settings)
	engine.downloader.client.CloseIdleConnections()
	return settings, nil
}
