package core

import (
	"context"
	"errors"
)

func (engine *nativeEngine) nativeAction(ctx context.Context, input nativeInput) (any, error) {
	engine.mu.Lock()
	exiting := engine.exiting
	engine.mu.Unlock()
	if exiting && input.Action != "prepareExit" && input.Action != "release" && input.Action != "cancelRead" && input.Action != "cancelPlayback" && input.Action != "diagnostics" && !(input.Action == "downloadMP4" && input.Command != "begin") && !(input.Action == "workLease" && input.Command == "end") {
		return nil, errors.New("應用正在關閉，已停止接受新工作")
	}
	for _, dispatch := range []func(context.Context, nativeInput) (any, bool, error){
		engine.nativeDeviceAction,
		engine.nativeCatalogAction,
		engine.nativeDownloadAction,
		engine.nativeMediaAction,
	} {
		value, handled, err := dispatch(ctx, input)
		if handled {
			return value, err
		}
	}
	return nil, errors.New("不支持的应用操作")
}
