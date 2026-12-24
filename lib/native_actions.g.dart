abstract final class NativeAction {
  static const cached = 'cached';
  static const cachedRecommendations = 'cachedRecommendations';
  static const cancelPlayback = 'cancelPlayback';
  static const cancelRead = 'cancelRead';
  static const cancelSourceJob = 'cancelSourceJob';
  static const catalog = 'catalog';
  static const categories = 'categories';
  static const controlDownloadBatch = 'controlDownloadBatch';
  static const controlDownloads = 'controlDownloads';
  static const cover = 'cover';
  static const detail = 'detail';
  static const downloadDirectory = 'downloadDirectory';
  static const downloads = 'downloads';
  static const enqueueDownloads = 'enqueueDownloads';
  static const batchSearchDownload = 'batchSearchDownload';
  static const fallback = 'fallback';
  static const initialize = 'initialize';
  static const lan = 'lan';
  static const localPlayback = 'localPlayback';
  static const metadata = 'metadata';
  static const moveDownloads = 'moveDownloads';
  static const preload = 'preload';
  static const prepareCover = 'prepareCover';
  static const prepareHandoff = 'prepareHandoff';
  static const rankingBoards = 'rankingBoards';
  static const rankings = 'rankings';
  static const recommendations = 'recommendations';
  static const release = 'release';
  static const resolve = 'resolve';
  static const resourceSettings = 'resourceSettings';
  static const saveResourceSettings = 'saveResourceSettings';
  static const sourceJob = 'sourceJob';
  static const sourceStatus = 'sourceStatus';
  static const storage = 'storage';
  static const suggestions = 'suggestions';
  static const updateSystemProxy = 'updateSystemProxy';
  static const workLease = 'workLease';
  static const diagnostics = 'diagnostics';
  static const updateDownloadEnvironment = 'updateDownloadEnvironment';
  static const prepareExit = 'prepareExit';
  static const downloadMP4 = 'downloadMP4';
  static const downloadTransfer = 'downloadTransfer';
  static const values = <String>{
    cached,
    cachedRecommendations,
    cancelPlayback,
    cancelRead,
    cancelSourceJob,
    catalog,
    categories,
    controlDownloadBatch,
    controlDownloads,
    cover,
    detail,
    downloadDirectory,
    downloads,
    enqueueDownloads,
    batchSearchDownload,
    fallback,
    initialize,
    lan,
    localPlayback,
    metadata,
    moveDownloads,
    preload,
    prepareCover,
    prepareHandoff,
    rankingBoards,
    rankings,
    recommendations,
    release,
    resolve,
    resourceSettings,
    saveResourceSettings,
    sourceJob,
    sourceStatus,
    storage,
    suggestions,
    updateSystemProxy,
    workLease,
    diagnostics,
    updateDownloadEnvironment,
    prepareExit,
    downloadMP4,
    downloadTransfer,
  };
  static const unrestrictedActions = <String>{
    cancelPlayback,
    cancelRead,
    initialize,
    release,
    updateSystemProxy,
    updateDownloadEnvironment,
    prepareExit,
  };
  static const hongguoActions = <String>{
    cachedRecommendations,
    recommendations,
    suggestions,
  };
  static const boardActions = <String>{rankings};
  static const sourceActions = <String>{
    cached,
    cancelSourceJob,
    catalog,
    categories,
    sourceJob,
    sourceStatus,
  };
  static const dramaActions = <String>{
    cover,
    detail,
    enqueueDownloads,
    localPlayback,
    metadata,
    preload,
    prepareCover,
    prepareHandoff,
    resolve,
  };
  static const downloadsActions = <String>{
    controlDownloadBatch,
    controlDownloads,
    batchSearchDownload,
    downloadDirectory,
    downloads,
    moveDownloads,
    storage,
    workLease,
    downloadMP4,
    downloadTransfer,
  };
  static const downloadDramaActions = <String>{enqueueDownloads, localPlayback};
  static const unrestrictedCommands = <String, Set<String>>{
    lan: {'stop', 'respond', 'cancel', 'disconnect'},
    workLease: {'end'},
    downloadTransfer: {'describeCancel'},
  };
}



