package core

import (
	"context"
	"errors"
)

func (engine *nativeEngine) nativeAction(ctx context.Context, input nativeInput) (any, error) {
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
