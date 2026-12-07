package core

import (
	"context"
	"errors"
	"io"
	"net/http"
	"net/url"
	"strings"
	"time"
)

func nativeDownloadResourceIdentity(address string) string {
	parsed, err := url.Parse(address)
	if err != nil {
		return address
	}
	query := parsed.Query()
	for key := range query {
		switch strings.ToLower(key) {
		case "expires", "expire", "signature", "sign", "token", "auth_key", "x-amz-date", "x-amz-expires", "x-amz-signature", "x-amz-credential", "x-amz-security-token":
			query.Del(key)
		}
	}
	parsed.RawQuery = query.Encode()
	parsed.Fragment = ""
	return parsed.String()
}

func (manager *nativeDownloads) validateDownloadIdentity(ctx context.Context, address, referer string, metadata nativeDownloadFileState) bool {
	if metadata.Validator == "" || metadata.Total <= 0 {
		return false
	}
	ctx, cancel := context.WithTimeout(ctx, 15*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodHead, address, nil)
	if err != nil {
		return false
	}
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", referer)
	request.Header.Set("Accept-Encoding", "identity")
	response, err := manager.engine.downloader.doMediaRequest(request)
	if err != nil {
		return false
	}
	defer response.Body.Close()
	return response.StatusCode == http.StatusOK && response.ContentLength == metadata.Total && nativeDownloadValidator(response.Header) == metadata.Validator
}

func (manager *nativeDownloads) downloadIdentityKey(ctx context.Context, address, referer string) ([]byte, error) {
	ctx, cancel := context.WithTimeout(ctx, 30*time.Second)
	defer cancel()
	request, err := http.NewRequestWithContext(ctx, http.MethodGet, address, nil)
	if err != nil {
		return nil, errors.New("影片密鑰地址無效")
	}
	request.Header.Set("User-Agent", userAgent)
	request.Header.Set("Referer", referer)
	response, err := manager.engine.downloader.doMediaRequest(request)
	if err != nil {
		return nil, errors.New("影片密鑰讀取失敗，請稍後重試")
	}
	defer response.Body.Close()
	if response.StatusCode != http.StatusOK {
		return nil, nativeDownloadError(response.StatusCode)
	}
	data, err := io.ReadAll(io.LimitReader(response.Body, 17))
	if err != nil || len(data) != 16 {
		return nil, errors.New("影片密鑰長度無效")
	}
	return data, nil
}
