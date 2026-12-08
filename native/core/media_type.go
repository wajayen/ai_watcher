package core

import (
	"context"
	"mime"
	"net/http"
	"net/url"
	"path"
	"strings"
	"time"
)

func nativeNormalizeMediaType(value string) string {
	kind, _, err := mime.ParseMediaType(value)
	if err != nil {
		return ""
	}
	switch strings.ToLower(kind) {
	case "application/vnd.apple.mpegurl", "application/x-mpegurl", "audio/mpegurl", "audio/x-mpegurl":
		return "application/vnd.apple.mpegurl"
	case "video/mp4", "application/mp4":
		return "video/mp4"
	case "video/x-matroska", "video/matroska":
		return "video/x-matroska"
	case "video/mp2t":
		return "video/mp2t"
	case "video/webm":
		return "video/webm"
	default:
		return ""
	}
}

func nativeMediaTypeFromAddress(address string) string {
	parsed, err := url.Parse(address)
	if err != nil {
		return ""
	}
	switch strings.ToLower(path.Ext(parsed.Path)) {
	case ".m3u8":
		return "application/vnd.apple.mpegurl"
	case ".mp4", ".m4v":
		return "video/mp4"
	case ".mkv":
		return "video/x-matroska"
	case ".ts":
		return "video/mp2t"
	case ".webm":
		return "video/webm"
	default:
		return ""
	}
}

func nativeMediaMIME(media providerMedia) string {
	if media.Playlist != "" {
		return "application/vnd.apple.mpegurl"
	}
	if kind := nativeNormalizeMediaType(media.MimeType); kind != "" {
		return kind
	}
	if len(media.CENCKey) > 0 {
		return "video/mp4"
	}
	return nativeMediaTypeFromAddress(media.URL)
}

func (downloader *Downloader) prepareMediaType(ctx context.Context, media providerMedia) providerMedia {
	media.MimeType = nativeMediaMIME(media)
	if media.MimeType != "" {
		return media
	}
	ctx, cancel := context.WithTimeout(providerMediaContext(ctx, media.credentials), 3*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, media.URL, nil)
	if err != nil {
		return media
	}
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", media.Referer)
	response, err := downloader.doMediaRequest(request)
	if err != nil {
		return media
	}
	defer response.Body.Close()
	if response.StatusCode >= 200 && response.StatusCode < 300 {
		media.MimeType = nativeNormalizeMediaType(response.Header.Get("Content-Type"))
	}
	return media
}
