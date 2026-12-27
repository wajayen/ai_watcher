package core

import (
	"context"
	"encoding/base64"
	"errors"
)

func (engine *nativeEngine) nativeMediaAction(ctx context.Context, input nativeInput) (any, bool, error) {
	switch input.Action {
	case "preload":
		value, err := engine.nativePreload(ctx, input)
		return value, true, err
	case "prepareHandoff":
		value, err := engine.nativeResolve(ctx, input)
		return value, true, err
	case "cover":
		value, err := engine.loadCover(ctx, input.Drama, input.Force)
		return value, true, err
	case "coverSyncFetch":
		value, err := engine.covers.coverSyncFetch(ctx, input.Drama)
		return value, true, err
	case "coverSyncInstall":
		data, decodeErr := base64.StdEncoding.DecodeString(input.CoverData)
		if decodeErr != nil {
			return nil, true, errors.New("海報資料解析失敗")
		}
		value, err := engine.covers.coverSyncInstall(input.Drama, data)
		return value, true, err
	case "prepareCover":
		value, err := engine.prepareCover(ctx, input.Drama)
		return value, true, err
	case "detail":
		value, err := engine.nativeDetail(ctx, input.Drama)
		return value, true, err
	case "metadata":
		value, err := engine.nativeMetadata(ctx, input.Drama)
		return value, true, err
	case "resolve", "fallback":
		playback, finish, err := engine.nativeBeginPlayback(ctx, input.Sequence)
		if err != nil {
			return nil, true, err
		}
		defer finish()
		if input.Action == "fallback" {
			value, err := engine.nativeNextPlayback(playback, input.Session)
			return value, true, err
		}
		value, err := engine.nativeResolve(playback, input)
		return value, true, err
	case "cancelPlayback":
		engine.nativeCancelPlayback(input.Sequence)
		return true, true, nil
	case "release":
		engine.nativeReleasePlayback(input.Session)
		return true, true, nil
	default:
		return nil, false, nil
	}
}
