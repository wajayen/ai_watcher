package core

import "context"

func (engine *nativeEngine) nativeDeviceAction(ctx context.Context, input nativeInput) (any, bool, error) {
	switch input.Action {
	case "prepareExit":
		return true, true, engine.prepareExit(ctx)
	case "diagnostics":
		return engine.exportDiagnostics(), true, nil
	case "lan":
		value, err := engine.nativeLAN(ctx, input.Command, input.LAN)
		return value, true, err
	case "updateSystemProxy":
		return true, true, engine.updateSystemProxy(input.SystemProxy)
	case "resourceSettings":
		return engine.resourceSettings(), true, nil
	case "saveResourceSettings":
		value, err := engine.saveResourceSettings(input.Settings)
		return value, true, err
	default:
		return nil, false, nil
	}
}
