package core

import (
	"errors"
	"fmt"
)

type providerPlaybackStage string

const (
	providerPlaybackStageRefresh  providerPlaybackStage = "刷新分集"
	providerPlaybackStageResolve  providerPlaybackStage = "解析播放地址"
	providerPlaybackStageEpisode  providerPlaybackStage = "讀取分集頁"
	providerPlaybackStageAddress  providerPlaybackStage = "驗證播放地址"
	providerPlaybackStagePlaylist providerPlaybackStage = "讀取播放清單"
)

type providerPlaybackError struct {
	source string
	stage  providerPlaybackStage
	cause  error
}

func (failure *providerPlaybackError) Error() string {
	return fmt.Sprintf("%s播放「%s」階段失敗：%v", failure.source, failure.stage, failure.cause)
}

func (failure *providerPlaybackError) Unwrap() error {
	return failure.cause
}

func wrapProviderPlaybackError(source string, stage providerPlaybackStage, cause error) error {
	if cause == nil {
		return nil
	}
	var failure *providerPlaybackError
	if errors.As(cause, &failure) {
		return cause
	}
	return &providerPlaybackError{source: source, stage: stage, cause: cause}
}
