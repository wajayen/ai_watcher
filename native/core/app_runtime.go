package core

import (
	"context"
	"crypto/tls"
	"encoding/json"
	"errors"
	"io"
	"net"
	"net/http"
	"os"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

func recordNativeOperation(input nativeInput, started time.Time, resultErr error) {
	if input.Action != "catalog" && input.Action != "categories" && input.Action != "detail" && input.Action != "resolve" {
		return
	}
	source := canonicalProviderSource(input.Source)
	if source == "" {
		source = sourceFromDramaID(input.Drama.ID)
	}
	nativeState.Lock()
	engine := nativeState.engine
	nativeState.Unlock()
	if engine == nil || engine.downloader == nil {
		return
	}
	stage := map[string]string{
		"catalog":    "目錄",
		"categories": "分類",
		"detail":     "詳情",
		"resolve":    "播放解析",
	}[input.Action]
	event := diagnosticEvent{
		Operation:  input.Action,
		Stage:      stage,
		Source:     source,
		DurationMS: time.Since(started).Milliseconds(),
		Message:    "操作完成",
		Level:      "info",
	}
	if resultErr != nil {
		event.Level = "error"
		event.Message = publicError(resultErr).Error()
		var backoff *requestBackoff
		if errors.As(resultErr, &backoff) {
			event.ErrorCode = "source_blocked"
		} else if errors.Is(resultErr, context.DeadlineExceeded) {
			event.ErrorCode = "timeout"
		} else if errors.Is(resultErr, context.Canceled) {
			event.ErrorCode = "cancelled"
		} else {
			event.ErrorCode = "operation_failed"
		}
	}
	engine.downloader.recordDiagnostic(event)
}

type Config struct {
	dataDir          string
	MaxPagesPerSort  int
	PageSize         int
	Retries          int
	InsecureTLS      bool
	HuangguoAIURL    string
	HuangguoVideoURL string
	HuangdouURL      string
	HongguoURL       string
	HuangjuURL       string
	HuangjuAPIURL    string
	GimyaiURL        string
	MvffmURL         string
	Token            string
	AESKeyHex        string
	InterfaceKey     string
	ParamKey         string
	ParamIV          string
	APIBase          string
	CDNURL           string
}

type Downloader struct {
	rankings              rankingCache
	cfg                   Config
	client                *http.Client
	huangdouDetails       map[string]huangdouDetailEntry
	huangdouDetailPending map[string]*huangdouDetailCall
	providerMu            sync.Mutex
	providerHosts         map[string]string
	limiter               *requestLimiter
	proxyRouter           *proxyRouter
	hongguoOnce           sync.Once
	hongguo               *hongguoAppClient
	openhgMu              sync.Mutex
	openhg                openhgPlaybackClient
	hongguoCookieMu       sync.Mutex
	hongguoCookie         string
	openhgSignerMu        sync.Mutex
	openhgSignerURL       string
	openhgSignerToken     string
	huangjuOnce           sync.Once
	huangju               *huangjuAPIClient
	diagnostics           *diagnosticLog
	apiMu                 sync.Mutex
	apiBase               string
	apiFailures           map[string]time.Time
	legacyOnce            sync.Once
	legacy                *legacyAPIClient
	previewMu             sync.Mutex
	previewSessions       map[string]*huangguoPreviewSession
	allowHongguoFallback  *atomic.Bool
}

func defaultConfig() Config { return Config{MaxPagesPerSort: 1, PageSize: 30, Retries: 2} }

type nativeDrama struct {
	MetadataSchema int      `json:"metadataSchema"`
	ID             string   `json:"id"`
	Source         string   `json:"source"`
	SourceID       string   `json:"sourceId"`
	Title          string   `json:"title"`
	Description    string   `json:"description"`
	Cover          string   `json:"cover"`
	Episodes       int      `json:"episodes"`
	Category       string   `json:"category"`
	Movie          bool     `json:"movie,omitempty"`
	VIP            *bool    `json:"vip"`
	Heat           string   `json:"heat,omitempty"`
	Views          string   `json:"views,omitempty"`
	OnlineDate     string   `json:"onlineDate,omitempty"`
	Tags           []string `json:"tags,omitempty"`
	ReleaseStatus  string   `json:"releaseStatus,omitempty"`
}

type nativeInput struct {
	DirectoryExact      bool                      `json:"directoryExact"`
	LANTransfer         nativeLANTransferInput    `json:"transfer"`
	MP4Error            string                    `json:"mp4Error"`
	Phase               string                    `json:"phase"`
	Progress            float64                   `json:"progress"`
	DownloadEnvironment nativeDownloadEnvironment `json:"downloadEnvironment"`
	ProtocolVersion     int                       `json:"protocolVersion,omitempty"`
	LAN                 json.RawMessage           `json:"lan"`
	ExpectedVersions    map[string]string         `json:"expectedVersions"`
	SystemProxy         nativeSystemProxy         `json:"systemProxy"`
	Settings            nativeResourceSettings    `json:"settings"`
	JobIDs              []string                  `json:"jobIds"`
	PlaybackSession     string                    `json:"playbackSession"`
	StartMS             int64                     `json:"startMs"`
	DurationMS          int64                     `json:"durationMs"`
	Board               string                    `json:"board"`
	Entries             []nativeDownloadEpisode   `json:"entries"`
	JobID               string                    `json:"jobId"`
	Command             string                    `json:"command"`
	Action              string                    `json:"action"`
	Directory           string                    `json:"directory"`
	Source              string                    `json:"source"`
	Page                int                       `json:"page"`
	Query               string                    `json:"query"`
	Category            string                    `json:"category"`
	Drama               nativeDrama               `json:"drama"`
	Chapter             Chapter                   `json:"chapter"`
	Index               int                       `json:"index"`
	Quality             int                       `json:"quality"`
	Session             string                    `json:"session"`
	Sequence            int64                     `json:"sequence"`
	Force               bool                      `json:"force"`
	CoverData           string                    `json:"coverData"`
}

const nativeProtocolVersion = 1

type nativeCatalogResult struct {
	aiPageMode         string
	Items              []nativeDrama `json:"items"`
	HasMore            bool          `json:"hasMore"`
	Page               int           `json:"page"`
	Warning            string        `json:"warning,omitempty"`
	LocalSearch        bool          `json:"localSearch"`
	Fresh              bool          `json:"fresh"`
	filteredMovieIDs   []string
	movieFilterVersion int
	replaceCache       bool
	hongguo            *hongguoCatalogState
	saveError          error
}

type nativePlan struct {
	MimeType        string            `json:"mimeType,omitempty"`
	DurationMS      int64             `json:"durationMs,omitempty"`
	ExpiresAt       int64             `json:"expiresAt,omitempty"`
	PrefetchedBytes int64             `json:"prefetchedBytes,omitempty"`
	Local           bool              `json:"local"`
	URL             string            `json:"url"`
	Headers         map[string]string `json:"headers"`
	Key             string            `json:"decryptionKey,omitempty"`
	Quality         int               `json:"quality"`
	Qualities       []int             `json:"qualities"`
	Session         string            `json:"session,omitempty"`
	RouteIndex      int               `json:"routeIndex"`
	RouteCount      int               `json:"routeCount"`
}

type nativeEngine struct {
	lanMu                    sync.Mutex
	lan                      *nativeLANServer
	settingsMu               sync.Mutex
	settings                 nativeResourceSettings
	readMu                   sync.Mutex
	reads                    map[string]nativeReadRequest
	readCount                int
	work                     map[string]bool
	downloads                *nativeDownloads
	downloader               *Downloader
	directory                string
	mu                       sync.Mutex
	catalogs                 map[string][]nativeDrama
	catalogStates            map[string]nativeCatalogState
	categoryOptions          map[string][]nativeCategory
	categoryMu               sync.Mutex
	categoryCheckedAt        map[string]time.Time
	hongguoCatalog           *hongguoCatalogState
	recommendations          map[string]nativeRecommendationState
	catalogSaveError         error
	catalogSaveVersion       uint64
	catalogSaveResultVersion uint64
	catalogWriter            nativeCatalogWriter
	exiting                  bool
	sourceSaveError          error
	covers                   *nativeCoverCache
	stream                   *nativeStreamServer
	playbacks                map[string]nativePlaybackChoice
	playbackMu               sync.Mutex
	playbackSequence         int64
	playbackCancel           context.CancelFunc
	sourceTasks              map[string]*nativeSourceTask
	sourceRecords            map[string]nativeSourceRecord
	sourceCatalogMu          sync.Mutex
	sourceCatalogs           map[string]chan struct{}
	sourceStatusMu           sync.Mutex
	sourceStatusCache        map[string]nativeSourceStatus
}

var nativeState struct {
	sync.Mutex
	engine *nativeEngine
}

func nativeText(value any) string {
	switch v := value.(type) {
	case string:
		return strings.TrimSpace(v)
	case map[string]any:
		for _, key := range []string{"url", "src", "cover", "image", "pic"} {
			if text := nativeText(v[key]); text != "" {
				return text
			}
		}
	case []any:
		for _, entry := range v {
			if text := nativeText(entry); text != "" {
				return text
			}
		}
	case json.Number:
		return string(v)
	case float64:
		return strconv.Itoa(int(v))
	case int:
		return strconv.Itoa(v)
	}
	return ""
}

func nativeNormalize(drama Drama) nativeDrama {
	cover := ""
	for _, value := range []any{drama.Cover, drama.CoverURL, drama.CoverURLSnake, drama.Image, drama.ImageURL, drama.ImageURLSnake, drama.Img, drama.Pic, drama.Picture, drama.Poster, drama.Thumb, drama.Thumbnail} {
		candidate := nativeText(value)
		if strings.HasPrefix(candidate, "//") {
			candidate = "https:" + candidate
		}
		if isProviderHTTPMediaURL(candidate) {
			cover = candidate
			break
		}
	}
	episodes := 0
	for _, value := range []any{drama.TotalEpisode, drama.TotalEpisodeSnake, drama.EpisodeCount, drama.EpisodeCountSnake, drama.ChapterCount, drama.ChapterCountSnake, drama.Total, drama.Episodes} {
		if count, _ := strconv.Atoi(nativeText(value)); count > episodes {
			episodes = count
		}
	}
	source, sourceID, _ := splitProviderDramaID(drama.ID)
	return nativeDrama{MetadataSchema: 1, ID: drama.ID, Source: source, SourceID: sourceID, Title: drama.DisplayTitle(),
		Description: firstNonEmpty(drama.Desc, drama.Intro), Cover: cover, Episodes: episodes,
		Category: nativeDramaCategory(drama), Movie: isMovieCatalogSource(source) || strings.Contains(nativeDramaCategory(drama), "電影"), VIP: drama.VIP,
		Heat: drama.Heat, Views: drama.Views, OnlineDate: providerReleaseDate(drama.OnlineDate),
		Tags: append([]string(nil), drama.Tags...), ReleaseStatus: drama.ReleaseStatus}
}

func nativeDramaCategory(drama Drama) string {
	category := firstNonEmpty(drama.CategoryName, drama.CategoryNameSnake, drama.TypeName, drama.TypeNameSnake, drama.SortName, drama.SortNameSnake, drama.Category)
	if category != "" {
		return category
	}
	switch drama.ChannelName {
	case "真人劇", "短劇", "漫劇", "AI 劇", "AI劇", "AI 短劇", "AI 漫劇", "AI 換脸", "AI 魔改":
		return drama.ChannelName
	}
	return ""
}

func newNativeEngine(directory string) (*nativeEngine, error) {
	if !filepath.IsAbs(directory) {
		return nil, errors.New("應用數據目錄無效")
	}
	if err := os.MkdirAll(directory, 0700); err != nil {
		return nil, err
	}
	cfg := defaultConfig()
	cfg.dataDir = directory
	router := &proxyRouter{}
	fallbackSetting := &atomic.Bool{}
	fallbackSetting.Store(true)
	d := &Downloader{cfg: cfg, providerHosts: map[string]string{}, proxyRouter: router,
		allowHongguoFallback: fallbackSetting,
		limiter:              newRequestLimiter(6, 250*time.Millisecond), diagnostics: newDiagnosticLog(directory)}
	transport := http.DefaultTransport.(*http.Transport).Clone()
	transport.TLSClientConfig = &tls.Config{MinVersion: tls.VersionTLS12}
	transport.MaxIdleConnsPerHost = 8
	transport.ResponseHeaderTimeout = 20 * time.Second
	transport.Proxy = router.proxy
	cdn := newCDNTransport(transport, newDNSResolver(transport))
	cdn.base.DialContext = dnsFallbackDial(cdn.base, cdn.resolver)
	d.client = &http.Client{Transport: newHuangguoBrowserTransport(cdn, d), Timeout: 120 * time.Second,
		CheckRedirect: func(request *http.Request, via []*http.Request) error {
			if len(via) >= 10 {
				return errors.New("站源重定向次數過多")
			}
			if len(via) > 0 && !strings.EqualFold(request.URL.Host, via[0].URL.Host) {
				request.Header.Del("X-Preview-Token")
			}
			return nil
		}}
	engine := &nativeEngine{downloader: d, directory: directory, catalogs: map[string][]nativeDrama{}, catalogStates: map[string]nativeCatalogState{}}
	engine.loadResourceSettings()
	d.loadRankingCache()
	engine.loadCatalogCache()
	engine.loadSourceRecords()
	engine.covers = newNativeCoverCache(directory, d)
	engine.downloads = newNativeDownloads(engine)
	return engine, nil
}

func dnsFallbackDial(base *http.Transport, resolver *dnsResolver) func(context.Context, string, string) (net.Conn, error) {
	inner := base.DialContext
	if inner == nil {
		inner = (&net.Dialer{Timeout: 10 * time.Second}).DialContext
	}
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		connection, err := inner(ctx, network, address)
		if err == nil {
			return connection, nil
		}
		lowered := strings.ToLower(err.Error())
		if !strings.Contains(lowered, "lookup") && !strings.Contains(lowered, "no such host") {
			return nil, err
		}
		host, port, splitErr := net.SplitHostPort(address)
		if splitErr != nil {
			return nil, err
		}
		entry, lookupErr := resolver.lookupEntry(ctx, host, "")
		if lookupErr != nil || len(entry.addresses) == 0 {
			return nil, err
		}
		for _, address := range entry.addresses {
			if fallback, dialErr := inner(ctx, network, address+":"+port); dialErr == nil {
				return fallback, nil
			}
		}
		return nil, err
	}
}

func NativeRequest(raw string) (result string) {
	defer func() {
		if recover() != nil {
			result = `{"protocolVersion":1,"ok":false,"error":"本地核心處理失敗，請重試","code":"internal_error"}`
		}
	}()
	var input nativeInput
	decoder := json.NewDecoder(strings.NewReader(raw))
	decoder.DisallowUnknownFields()
	if len(raw) > 1<<20 || decoder.Decode(&input) != nil {
		return `{"protocolVersion":1,"ok":false,"error":"請求格式無效","code":"invalid_request"}`
	}
	var trailing any
	if decoder.Decode(&trailing) != io.EOF {
		return `{"protocolVersion":1,"ok":false,"error":"請求格式無效","code":"invalid_request"}`
	}
	if input.ProtocolVersion != nativeProtocolVersion {
		return `{"protocolVersion":1,"ok":false,"error":"應用與原生核心通訊版本不一致，請使用同一版本的完整安裝包","code":"protocol_version"}`
	}
	if _, ok := nativeProtocolActions[input.Action]; !ok {
		return `{"protocolVersion":1,"ok":false,"error":"原生核心操作不在通訊協定中","code":"invalid_action"}`
	}
	started := time.Now()
	data, err := nativeDispatch(input)
	recordNativeOperation(input, started, err)
	envelope := map[string]any{"protocolVersion": nativeProtocolVersion, "ok": err == nil}
	if err != nil {
		envelope["error"] = publicError(err).Error()
		var lanFailure *nativeLANFailure
		if errors.As(err, &lanFailure) {
			envelope["code"] = lanFailure.code
		}
		var providerFailure *nativeProviderError
		if errors.As(err, &providerFailure) {
			envelope["code"] = "provider_operation"
			envelope["source"] = providerFailure.source
			envelope["operation"] = providerFailure.operation
		}
		var playbackFailure *providerPlaybackError
		if errors.As(err, &playbackFailure) {
			envelope["playbackStage"] = playbackFailure.stage
		}
		var huangdouFailure *huangdouAPIError
		if errors.As(err, &huangdouFailure) && huangdouFailure.code == "preview" {
			envelope["code"] = "playback_preview"
		}
		if errors.Is(err, errHuangjuGuestExpired) {
			envelope["code"] = "playback_authorization"
		}
		if errors.Is(err, errPlaybackCredentialsExpired) {
			envelope["code"] = "playback_expired"
		}
		if errors.Is(err, errNativeLocalFile) {
			envelope["code"] = "local_media"
		}
		var backoff *requestBackoff
		if errors.As(err, &backoff) {
			envelope["code"] = "source_blocked"
			envelope["retryAt"] = backoff.until
		}
		source := canonicalProviderSource(input.Source)
		if source == "" {
			source = sourceFromDramaID(input.Drama.ID)
		}
		if !errors.Is(err, context.Canceled) && (input.Action == "catalog" || input.Action == "detail" || input.Action == "resolve") {
			nativeState.Lock()
			engine := nativeState.engine
			nativeState.Unlock()
			if engine != nil && nativeSourceAvailable(source) {
				engine.changeSourceRecord(source, func(record *nativeSourceRecord) {
					record.Error = publicError(err).Error()
					if backoff != nil {
						record.RetryAt = backoff.until
					}
					if !record.Running {
						record.Stage, record.FinishedAt = "访問失敗", time.Now()
					}
				})
			}
		}
	} else {
		envelope["data"] = data
	}
	body, marshalErr := json.Marshal(envelope)
	if marshalErr != nil {
		return `{"protocolVersion":1,"ok":false,"error":"無法讀取站源返回的數據","code":"response_encoding"}`
	}
	return string(body)
}

func nativeDispatch(input nativeInput) (any, error) {
	if err := nativeAuthorizeInput(input); err != nil {
		return nil, err
	}
	nativeState.Lock()
	if input.Action == "initialize" {
		nativeProviderAdapterOnce.Do(func() { nativeProviderAdapters = buildNativeProviderAdapters() })
		registryRepaired, registryErr := validateNativeProviderRegistry(nativeSourceRegistryStatus, nativeProviderAdapters)
		if registryErr != nil {
			nativeState.Unlock()
			return nil, registryErr
		}
		if nativeState.engine == nil {
			engine, err := newNativeEngine(input.Directory)
			if err != nil {
				nativeState.Unlock()
				return nil, err
			}
			nativeState.engine = engine
		}
		nativeState.Unlock()
		return map[string]any{
			"version": buildVersion, "buildIdentity": buildIdentity, "sourceRegistry": nativeSourceRegistryFingerprint, "standalone": true, "allSources": buildAllSources == "true",
			"registryRepaired":   registryRepaired,
			"sourceCapabilities": nativeSourceCapabilitiesMap(),
			"sourceSearch":       nativeSourceSearchCapabilities(),
			"sourceCategories":   nativeSourceCategoryCapabilities(),
		}, nil
	}
	engine := nativeState.engine
	nativeState.Unlock()
	if engine == nil {
		return nil, errors.New("應用核心尚未就绪，請重新打開應用")
	}
	duration := 60 * time.Second
	if input.Action == "moveDownloads" || input.Action == "downloadMP4" && input.Command == "commit" {
		duration = 10 * time.Minute
	} else if input.Action == "preload" {
		duration = 15 * time.Second
	}
	ctx, cancel := context.WithTimeout(context.Background(), duration)
	defer cancel()
	if input.Action == "preload" || input.Action == "prepareHandoff" || input.Session != "" && (input.Action == "detail" || input.Action == "catalog" || input.Action == "categories" || input.Action == "suggestions" || input.Action == "recommendations" || input.Action == "metadata") {
		work, finish, err := engine.beginRead(ctx, input)
		if err != nil {
			return nil, err
		}
		defer finish()
		ctx = work
	}
	return engine.nativeAction(ctx, input)
}

func (engine *nativeEngine) nativeCatalog(ctx context.Context, input nativeInput) (nativeCatalogResult, error) {
	source := canonicalProviderSource(input.Source)
	if !isHuangguoProviderSource(source) {
		return nativeCatalogResult{}, errors.New("請選擇有效站源")
	}
	category := strings.TrimSpace(input.Category)
	if !validNativeCategory(source, category) {
		return nativeCatalogResult{}, errors.New("内容分類無效")
	}
	cacheKey := nativeCatalogKey(source, category)
	if err := ctx.Err(); err != nil {
		return nativeCatalogResult{}, err
	}
	page := max(1, input.Page)
	query := strings.TrimSpace(input.Query)
	if query == "" {
		if retried, err := engine.retryCatalogSave(); retried {
			cached := engine.nativeCached(cacheKey)
			if !isMovieCatalogSource(source) && (err != nil || len(cached.Items) > 0) {
				return cached, nil
			}
		}
	}
	if query == "" && page == 1 && !input.Force {
		if cached := engine.nativeCached(cacheKey); cached.Fresh {
			if !isMovieCatalogSource(source) || engine.movieCatalogFilterVersion(cacheKey) >= nativeMoviePlayableFilterVersion {
				return cached, nil
			}
			filtered, rejected, complete, err := engine.filterPlayableMovieItems(ctx, source, cached.Items)
			if err != nil {
				return nativeCatalogResult{}, err
			}
			cached.Items = filtered
			cached.filteredMovieIDs = rejected
			cached.movieFilterVersion = 0
			cached.replaceCache = true
			if complete {
				cached.movieFilterVersion = nativeMoviePlayableFilterVersion
			} else {
				cached.Warning = joinNativeWarnings(cached.Warning, "部分電影的播放來源無法確認，已先隱藏")
				cached.Fresh = false
			}
			if err := engine.saveCatalogCache(cacheKey, &cached); err != nil {
				cached.Warning = joinNativeWarnings(cached.Warning, err.Error())
				cached.Fresh = false
			}
			return cached, nil
		}
	}
	result := nativeCatalogResult{Items: []nativeDrama{}, Page: page}
	if query != "" {
		if adapter, ok := nativeProviderForSource(source); ok && adapter.search != nil {
			searchPage, err := adapter.search(ctx, engine, query, page)
			if err != nil {
				return result, newNativeProviderError(source, "搜尋", err)
			}
			searchItems := make([]nativeDrama, 0, len(searchPage.Items))
			for _, drama := range searchPage.Items {
				searchItems = append(searchItems, nativeNormalize(drama))
			}
			if isMovieCatalogSource(source) {
				var rejected []string
				var complete bool
				searchItems, rejected, complete, err = engine.filterPlayableMovieItems(ctx, source, searchItems)
				result.filteredMovieIDs = rejected
				if err != nil {
					return result, err
				}
				if !complete {
					result.Warning = "部分電影的播放來源無法確認，已先隱藏"
				}
			}
			for _, drama := range searchItems {
				result.Items = append(result.Items, drama)
			}
			if searchPage.Page >= page {
				result.Page = searchPage.Page
			}
			result.HasMore = searchPage.HasMore
			result.Warning = joinNativeWarnings(result.Warning, searchPage.Warning)
			if searchPage.Limited && result.Warning == "" {
				result.Warning = "已显示當前可獲取的匹配結果，使用更完整的劇名可继續查找"
			}
			if source == sourceHongguo {
				result.Page = 1
			}
			return result, nil
		}
		engine.mu.Lock()
		items := append([]nativeDrama{}, engine.catalogs[source]...)
		engine.mu.Unlock()
		for _, item := range items {
			text := hongguoSearchText(item.Title + " " + item.Description + " " + strings.Join(item.Tags, " "))
			matches := true
			for _, word := range strings.Fields(query) {
				matches = matches && strings.Contains(text, hongguoSearchText(word))
			}
			if matches {
				result.Items = append(result.Items, item)
			}
		}
		if isMovieCatalogSource(source) {
			var rejected []string
			var complete bool
			var filterErr error
			result.Items, rejected, complete, filterErr = engine.filterPlayableMovieItems(ctx, source, result.Items)
			result.filteredMovieIDs = rejected
			if filterErr != nil {
				return nativeCatalogResult{}, filterErr
			}
			if !complete {
				result.Warning = "部分電影的播放來源無法確認，已先隱藏"
			}
		}
		result.LocalSearch = true
		return result, nil
	}
	unlock, lockErr := engine.lockSourceCatalog(ctx, source)
	if lockErr != nil {
		return nativeCatalogResult{}, lockErr
	}
	defer unlock()
	if err := ctx.Err(); err != nil {
		return result, err
	}
	adapter, ok := nativeProviderForSource(source)
	if !ok {
		return result, errors.New("請選擇有效站源")
	}
	pageResult, err := adapter.catalogPage(ctx, engine, page, category)
	items := pageResult.Items
	result.HasMore = pageResult.HasMore
	result.hongguo = pageResult.Hongguo
	result.aiPageMode = pageResult.AIPageMode
	if err != nil && len(items) == 0 {
		return result, err
	}
	if len(items) == 0 && page == 1 && source != sourceHuangju && !isMovieCatalogSource(source) {
		return result, errors.New("站源暫未返回劇集，請稍后刷新")
	}
	if err != nil {
		result.Warning = publicError(err).Error()
	}
	nativeItems := make([]nativeDrama, 0, len(items))
	for _, drama := range items {
		nativeItems = append(nativeItems, nativeNormalize(drama))
	}
	if isMovieCatalogSource(source) && len(nativeItems) > 0 {
		oldFilterVersion := engine.movieCatalogFilterVersion(cacheKey)
		var rejected []string
		var complete bool
		var publish func([]nativeDrama)
		if page == 1 && validNativeRead(input) {
			publish = func(items []nativeDrama) { engine.movieCatalogProgress(input, items) }
		}
		nativeItems, rejected, complete, err = engine.filterPlayableMovieItemsProgress(ctx, source, nativeItems, publish)
		if err != nil {
			return nativeCatalogResult{}, err
		}
		result.filteredMovieIDs = rejected
		if complete {
			result.movieFilterVersion = nativeMoviePlayableFilterVersion
		} else {
			result.Warning = joinNativeWarnings(result.Warning, "部分電影的播放來源無法確認，已先隱藏")
		}
		result.replaceCache = page == 1 && oldFilterVersion < nativeMoviePlayableFilterVersion
	}
	if len(nativeItems) == 0 && len(pageResult.Items) == 0 && page == 1 && source != sourceHuangju {
		return result, errors.New("站源暫未返回劇集，請稍后刷新")
	}
	seen := map[string]bool{}
	if result.aiPageMode != "" && page > 1 {
		engine.mu.Lock()
		for _, id := range engine.catalogStates[cacheKey].AISeen {
			seen[id] = true
		}
		engine.mu.Unlock()
	}
	for _, drama := range nativeItems {
		if drama.ID == "" || seen[drama.ID] {
			continue
		}
		seen[drama.ID] = true
		result.Items = append(result.Items, drama)
	}
	if result.aiPageMode != "" && page > 1 && len(nativeItems) > 0 && len(result.Items) == 0 {
		return result, errors.New("黃果 AI 分頁內容重複，已停止載入，請重新整理")
	}
	engine.saveCatalogCache(cacheKey, &result)
	return result, nil
}

func (engine *nativeEngine) nativeDetail(ctx context.Context, drama nativeDrama) (any, error) {
	source, sourceID, valid := splitProviderDramaID(drama.ID)
	if !valid {
		return nil, errors.New("劇集信息無效，請刷新劇庫")
	}
	adapter, ok := nativeProviderForSource(source)
	if !ok {
		return nil, errors.New("請選擇有效站源")
	}
	if source == sourceHuangguoAI {
		expected := drama.Episodes
		engine.mu.Lock()
		for _, cached := range engine.catalogs[source] {
			if cached.ID == drama.ID {
				expected = max(expected, cached.Episodes)
				break
			}
		}
		engine.mu.Unlock()
		ctx = context.WithValue(ctx, aiExpectedCount{}, expected)
	}
	title, raw, chapters, err := adapter.detailDrama(ctx, engine.downloader, sourceID)
	if err != nil {
		var block *requestBackoff
		if source == sourceHuangguoVideo && errors.As(err, &block) {
			engine.changeSourceRecord(source, func(r *nativeSourceRecord) {
				if !r.Running && block.until.After(r.RetryAt) {
					r.Operation = "detail"
					r.Stage = "詳情暫時受限"
					r.RetryAt = block.until
					r.Error = publicError(err).Error()
				}
			})
		}
		return nil, err
	}
	if len(chapters) == 0 {
		return nil, errors.New("该劇暫時没有可播放的分集")
	}
	if title != "" && title != "短劇" {
		drama.Title = title
	}
	if raw.ID == drama.ID {
		drama = mergeNativeDrama(drama, nativeNormalize(raw))
	}
	if source == sourceHongguo {
		raw := engine.downloader.hongguoCachedDrama(Drama{ID: drama.ID, Title: drama.Title, Source: source})
		drama = mergeNativeDrama(drama, nativeNormalize(raw))
	}
	if source == sourceHuangdou {
		if row, err := engine.downloader.huangdouDetail(ctx, sourceID); err == nil {
			fresh := nativeNormalize(huangdouDramaFromMap(row))
			if fresh.ID == drama.ID {
				drama = mergeNativeDrama(drama, fresh)
			}
		}
	}
	drama.Source, drama.SourceID, drama.Episodes = source, sourceID, len(chapters)
	if source == sourceHuangju {
		drama.Episodes = max(drama.Episodes, nativeNormalize(raw).Episodes)
	}
	warning := ""
	if err := engine.saveDetailMetadata(drama); err != nil {
		warning = err.Error()
	}
	stampNativeEpisodeOrder(drama.ID, chapters)
	return map[string]any{"drama": drama, "chapters": chapters, "warning": warning}, nil
}

func (engine *nativeEngine) nativeResolve(ctx context.Context, input nativeInput) (nativePlan, error) {
	if _, _, valid := splitProviderDramaID(input.Drama.ID); !valid {
		return nativePlan{}, errors.New("劇集信息無效")
	}
	if !input.Force && engine.downloads != nil {
		if plan, found, err := engine.downloads.localPlan(input.Drama.ID, input.Index, input.Chapter); found || err != nil {
			if input.Action != "prepareHandoff" || !errors.Is(err, errNativeLocalFile) {
				return plan, err
			}
		}
	}
	task := Task{DramaID: input.Drama.ID, DramaTitle: input.Drama.Title, Chapter: input.Chapter, Index: input.Index}
	resolveStarted := time.Now()
	media, err := engine.downloader.resolveProviderMedia(ctx, task)
	resolveElapsed := time.Since(resolveStarted).Milliseconds()
	routeSource := canonicalProviderSource(sourceFromDramaID(task.DramaID))
	if err != nil {
		engine.observeNativeRoute(routeSource, false, resolveElapsed, 0)
		return nativePlan{}, err
	}
	choice := nativePlaybackChoices(media, input.Quality, engine.nativeRouteWindows(task.DramaID))
	engine.observeNativeRoute(routeSource, true, resolveElapsed, choice.media[choice.index].Quality)
	return engine.nativeOpenPlayback(ctx, choice)
}
