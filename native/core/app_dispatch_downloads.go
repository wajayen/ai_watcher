package core

import "context"

func (engine *nativeEngine) nativeDownloadAction(ctx context.Context, input nativeInput) (any, bool, error) {
	switch input.Action {
	case "downloadTransfer":
		value, err := engine.downloads.lanTransfer(ctx, input)
		return value, true, err
	case "downloadMP4":
		value, err := engine.downloads.processMP4(ctx, input)
		return value, true, err
	case "updateDownloadEnvironment":
		return engine.updateDownloadEnvironment(input.DownloadEnvironment), true, nil
	case "controlDownloadBatch":
		value, err := engine.downloads.controlBatchExpected(ctx, input.JobIDs, input.Command, input.ExpectedVersions)
		if err == nil {
			err = engine.downloads.flushDownloads(ctx)
		}
		return value, true, err
	case "downloadDirectory":
		if input.Command == "repairIndex" {
			return true, true, engine.downloads.repairDownloadIndex()
		}
		if input.Command == "retryAccess" {
			if err := engine.downloads.retryStorageAccess(); err != nil {
				return nil, true, err
			}
			if err := engine.downloads.flushDownloads(ctx); err != nil {
				return nil, true, err
			}
		}
		engine.downloads.mu.Lock()
		root := engine.downloads.root
		engine.downloads.mu.Unlock()
		return map[string]string{"directory": root}, true, nil
	case "storage":
		value, err := engine.storage()
		return value, true, err
	case "moveDownloads":
		return true, true, engine.moveDownloads(ctx, input.Directory, input.DirectoryExact)
	case "workLease":
		count, err := engine.workLease(input.JobID, input.Command)
		return map[string]int{"count": count}, true, err
	case "downloads":
		jobs, err := engine.downloads.snapshot()
		pending, warning, rescue := engine.downloads.downloadSaveStatus()
		return map[string]any{"jobs": jobs, "saving": pending, "warning": warning, "indexRescue": rescue}, true, err
	case "enqueueDownloads":
		added, err := engine.downloads.enqueueContext(ctx, input)
		if err == nil {
			err = engine.downloads.flushDownloads(ctx)
		}
		return map[string]int{"added": added}, true, err
	case "controlDownloads":
		err := engine.downloads.controlContext(ctx, input.JobID, input.Command, "")
		if err == nil {
			err = engine.downloads.flushDownloads(ctx)
		}
		return true, true, err
	case "localPlayback":
		plan, _, err := engine.downloads.localPlan(input.Drama.ID, input.Index, input.Chapter)
		return plan, true, err
	default:
		return nil, false, nil
	}
}

