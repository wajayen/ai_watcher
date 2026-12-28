import 'dart:convert';

import 'app_build.dart';

part 'source_registry.g.dart';

class SourceSearch {
  const SourceSearch({
    this.online = false,
    this.paged = false,
    this.suggestions = false,
  });

  factory SourceSearch.fromJson(Map<dynamic, dynamic> json) => SourceSearch(
    online: json['online'] == true,
    paged: json['paged'] == true,
    suggestions: json['suggestions'] == true,
  );

  final bool online;
  final bool paged;
  final bool suggestions;
}

class SourceCapabilities {
  const SourceCapabilities({
    this.search = const SourceSearch(),
    this.categories = true,
    this.catalogPaged = true,
    this.downloads = true,
    this.casting = true,
  });
  factory SourceCapabilities.fromJson(Map<dynamic, dynamic> json) =>
      SourceCapabilities(
        search: json['search'] is Map
            ? SourceSearch.fromJson(json['search'] as Map)
            : const SourceSearch(),
        categories: json['categories'] == true,
        catalogPaged: json['catalogPaged'] == true,
        downloads: json['downloads'] == true,
        casting: json['casting'] == true,
      );
  final SourceSearch search;
  final bool categories;
  final bool catalogPaged;
  final bool downloads;
  final bool casting;
}

class SourceSite {
  const SourceSite(this.id, this.name, this.description);
  final String id;
  final String name;
  final String description;
  String get groupId => sourceRegistryGroups[id] ?? id;
  String get groupName => sourceRegistryGroupNames[groupId] ?? name;
  String get entryName => sourceRegistryEntries[id] ?? name;
  String get catalogPausedReason =>
      sourceRegistryCatalogPausedReasons[id] ?? '';
  bool get catalogEnabled => catalogPausedReason.isEmpty;
  String get stage => sourceRegistryStatus[id] ?? 'retired';

  static const hongguo = SourceSite('hongguo', '紅果', '短劇 · 漫劇 · AI 劇');
  static const knownValues = sourceRegistryKnown;
  static const retiredIDs = sourceRegistryRetired;
  static const values = allSourcesEnabled ? sourceRegistryActive : [hongguo];
  static bool isAvailable(String id) => values.any((site) => site.id == id);
  static SourceSite byId(String id) =>
      knownValues.firstWhere((site) => site.id == id, orElse: () => hongguo);
}

class SourceGroup {
  const SourceGroup(this.id, this.name, this.sources);
  final String id;
  final String name;
  final List<SourceSite> sources;

  static List<SourceGroup> fromSources(Iterable<SourceSite> sources) {
    final groups = <String, List<SourceSite>>{};
    for (final source in sources) {
      (groups[source.groupId] ??= []).add(source);
    }
    const ordered = sourceRegistryOrder;
    final keys = [
      ...groups.keys.where((key) => !ordered.contains(key)),
      ...ordered.where(groups.containsKey),
    ];
    return [
      for (final key in keys)
        SourceGroup(key, groups[key]!.first.groupName, groups[key]!),
    ];
  }
}

class CatalogCategory {
  const CatalogCategory(this.id, this.name, {this.local = false});
  static const all = CatalogCategory('', '全部');
  final String id;
  final String name;
  final bool local;
  factory CatalogCategory.fromJson(Map<String, dynamic> json) =>
      CatalogCategory(
        json['id'] as String? ?? '',
        json['name'] as String? ?? '全部',
      );
}

int intValue(Object? value) =>
    value is num ? value.toInt() : int.tryParse('$value') ?? 0;

class Drama {
  const Drama({
    required this.id,
    required this.source,
    required this.title,
    this.sourceId = '',
    this.description = '',
    this.cover = '',
    this.episodes = 0,
    this.category = '',
    this.movie = false,
    bool? vip,
    this.heat = '',
    this.views = '',
    this.onlineDate = '',
    this.tags = const [],
    this.releaseStatus = '',
  }) : vipStatus = vip;
  final String id;
  final String source;
  final String sourceId;
  final String title;
  final String description;
  final String cover;
  final int episodes;
  final String category;
  final bool movie;
  final bool? vipStatus;
  bool get vip => vipStatus == true;
  final String heat;
  final String views;
  final String onlineDate;
  final List<String> tags;
  final String releaseStatus;
  String get releaseLabel => switch (releaseStatus) {
    'finished' || 'completed' => '已完結',
    'ongoing' => '連載中',
    _ => '狀態未知',
  };

  factory Drama.fromJson(Map<String, dynamic> json) => Drama(
    id: json['id'] as String? ?? '',
    source: json['source'] as String? ?? 'hongguo',
    sourceId: json['sourceId'] as String? ?? '',
    title: json['title'] as String? ?? '短劇',
    description: json['description'] as String? ?? '',
    cover: json['cover'] as String? ?? '',
    episodes: intValue(json['episodes']),
    category: json['category'] as String? ?? '',
    movie: json['movie'] == true,
    vip: json['vip'] == true
        ? true
        : json['vip'] == false &&
              (json['source'] != 'huangdou' ||
                  intValue(json['metadataSchema']) >= 1)
        ? false
        : null,
    heat: json['heat']?.toString() ?? '',
    views: json['views']?.toString() ?? '',
    onlineDate: json['onlineDate'] as String? ?? '',
    tags: (json['tags'] as List? ?? const []).whereType<String>().toList(),
    releaseStatus: json['releaseStatus'] as String? ?? '',
  );
  Map<String, dynamic> toJson() => {
    'metadataSchema': 1,
    'id': id,
    'source': source,
    'sourceId': sourceId,
    'title': title,
    'description': description,
    'cover': cover,
    'episodes': episodes,
    'category': category,
    'movie': movie,
    'vip': vipStatus,
    'heat': heat,
    'views': views,
    'onlineDate': onlineDate,
    'tags': tags,
    'releaseStatus': releaseStatus,
  };

  Drama merge(Drama fresh) {
    if (id != fresh.id) return fresh;
    const genericCategories = {
      '短劇',
      '真人劇',
      '漫劇',
      'AI劇',
      'AI 劇',
      'AI短劇',
      'AI 短劇',
      'AI漫劇',
      'AI 漫劇',
    };
    return Drama(
      id: id,
      source: fresh.source.isEmpty ? source : fresh.source,
      sourceId: fresh.sourceId.isEmpty ? sourceId : fresh.sourceId,
      title: fresh.title.isEmpty || fresh.title == '短劇' ? title : fresh.title,
      description: fresh.description.isEmpty ? description : fresh.description,
      cover: fresh.cover.isEmpty ? cover : fresh.cover,
      episodes: fresh.episodes > 0 ? fresh.episodes : episodes,
      category:
          fresh.category.isEmpty ||
              genericCategories.contains(fresh.category) &&
                  category.isNotEmpty &&
                  !genericCategories.contains(category)
          ? category
          : fresh.category,
      movie: fresh.movie || movie,
      vip: fresh.vipStatus ?? vipStatus,
      heat: fresh.heat.isEmpty ? heat : fresh.heat,
      views: fresh.views.isEmpty ? views : fresh.views,
      onlineDate: fresh.onlineDate.isEmpty ? onlineDate : fresh.onlineDate,
      tags: fresh.tags.isEmpty ? tags : fresh.tags,
      releaseStatus:
          fresh.releaseStatus.isEmpty || fresh.releaseStatus == 'unknown'
          ? releaseStatus
          : fresh.releaseStatus,
    );
  }
}

class Episode {
  Episode(this.raw, int fallback)
    : id = raw['id'] as String? ?? '',
      title = raw['title'] as String? ?? '第$fallback集',
      number = intValue(raw['currentEpisode']) > 0
          ? intValue(raw['currentEpisode'])
          : fallback,
      vip = raw['vip'] == true;
  final Map<String, dynamic> raw;
  final String id;
  String get identity => id.isNotEmpty ? 'id:$id' : 'number:$number';
  int get sequenceOrder => intValue(raw['sequenceOrder']);
  int get sequenceCount => intValue(raw['sequenceCount']);
  String get sequenceRevision => raw['sequenceRevision'] as String? ?? '';
  final String title;
  final int number;
  final bool vip;
}

class DramaDetail {
  DramaDetail(this.drama, this.episodes, {this.warning = ''});
  final Drama drama;
  final List<Episode> episodes;
  final String warning;
  factory DramaDetail.fromJson(Map<String, dynamic> json) {
    final rows = json['chapters'] as List? ?? const [];
    return DramaDetail(
      Drama.fromJson(Map<String, dynamic>.from(json['drama'] as Map)),
      [
        for (var i = 0; i < rows.length; i++)
          Episode(Map<String, dynamic>.from(rows[i] as Map), i + 1),
      ],
      warning: json['warning'] as String? ?? '',
    );
  }
}

class CatalogPage {
  CatalogPage(
    this.items, {
    this.hasMore = false,
    this.warning = '',
    this.page = 1,
    this.fresh = false,
    this.pendingSources = const [],
    this.failedSources = const {},
  });
  final List<Drama> items;
  final bool hasMore;
  final String warning;
  final int page;
  final bool fresh;
  final List<String> pendingSources;
  final Map<String, String> failedSources;
  factory CatalogPage.fromJson(Map<String, dynamic> json) => CatalogPage(
    [
      for (final row in json['items'] as List? ?? const [])
        Drama.fromJson(Map<String, dynamic>.from(row as Map)),
    ],
    hasMore: json['hasMore'] == true,
    warning: json['warning'] as String? ?? '',
    page: intValue(json['page']) > 0 ? intValue(json['page']) : 1,
    fresh: json['fresh'] == true,
  );
}

enum PlaybackOrigin { local, lan, online }

class PlaybackPlan {
  const PlaybackPlan({
    required this.url,
    this.mimeType = '',
    this.headers = const {},
    this.decryptionKey = '',
    this.quality = 0,
    this.qualities = const [],
    this.session = '',
    this.prefetchedBytes = 0,
    this.durationMs = 0,
    this.expiresAt = 0,
    this.routeIndex = 0,
    this.routeCount = 1,
    this.local = false,
    this._origin,
    this.peerID = '',
  });
  final PlaybackOrigin? _origin;
  PlaybackOrigin get origin =>
      _origin ?? (local ? PlaybackOrigin.local : PlaybackOrigin.online);
  final String peerID;
  final String url;
  final String mimeType;
  final Map<String, String> headers;
  final String decryptionKey;
  final int quality;
  final List<int> qualities;
  final String session;
  final int prefetchedBytes;
  final int durationMs;
  Duration get duration => Duration(milliseconds: durationMs);
  final int expiresAt;
  final int routeIndex;
  final int routeCount;
  final bool local;
  bool get hasAlternative => session.isNotEmpty && routeIndex + 1 < routeCount;
  factory PlaybackPlan.fromJson(Map<String, dynamic> json) => PlaybackPlan(
    url: json['url'] as String? ?? '',
    mimeType: json['mimeType'] as String? ?? '',
    local: json['local'] == true,
    headers: (json['headers'] as Map? ?? {}).map(
      (key, value) => MapEntry(key.toString(), value.toString()),
    ),
    decryptionKey: json['decryptionKey'] as String? ?? '',
    quality: intValue(json['quality']),
    qualities: (json['qualities'] as List? ?? []).map(intValue).toSet().toList()
      ..sort((a, b) => b.compareTo(a)),
    session: json['session'] as String? ?? '',
    prefetchedBytes: intValue(json['prefetchedBytes']),
    durationMs: intValue(json['durationMs']),
    expiresAt: intValue(json['expiresAt']),
    routeIndex: intValue(json['routeIndex']),
    routeCount: intValue(json['routeCount']) > 0
        ? intValue(json['routeCount'])
        : 1,
  );
}

class WatchEntry {
  WatchEntry({
    required this.drama,
    required this.episode,
    this.episodeId = '',
    this.sequenceOrder = 0,
    this.sequenceCount = 0,
    this.sequenceRevision = '',
    required this.position,
    required this.duration,
    required this.updatedAt,
  });
  final Drama drama;
  final int episode;
  final String episodeId;
  final int sequenceOrder, sequenceCount;
  final String sequenceRevision;
  bool matches(Episode item) =>
      episodeId.isNotEmpty ? item.id == episodeId : item.number == episode;
  final double position;
  final double duration;
  final DateTime updatedAt;
  bool get finished => duration > 1 && position >= duration - 1;
  Map<String, dynamic> toJson() => {
    'drama': drama.toJson(),
    'episode': episode,
    if (episodeId.isNotEmpty) 'episodeId': episodeId,
    if (sequenceOrder > 0) 'sequenceOrder': sequenceOrder,
    if (sequenceCount > 0) 'sequenceCount': sequenceCount,
    if (sequenceRevision.isNotEmpty) 'sequenceRevision': sequenceRevision,
    'position': position,
    'duration': duration,
    'updatedAt': updatedAt.toIso8601String(),
  };
  factory WatchEntry.fromJson(Map<String, dynamic> json) => WatchEntry(
    drama: Drama.fromJson(Map<String, dynamic>.from(json['drama'] as Map)),
    episode: intValue(json['episode']),
    episodeId: json['episodeId'] as String? ?? '',
    sequenceOrder: intValue(json['sequenceOrder']),
    sequenceCount: intValue(json['sequenceCount']),
    sequenceRevision: json['sequenceRevision'] as String? ?? '',
    position: (json['position'] as num?)?.toDouble() ?? 0,
    duration: (json['duration'] as num?)?.toDouble() ?? 0,
    updatedAt:
        DateTime.tryParse(json['updatedAt'].toString()) ?? DateTime(2000),
  );
}

class DownloadJob {
  const DownloadJob({
    required this.id,
    required this.drama,
    required this.episode,
    required this.state,
    this.bytes = 0,
    this.total = 0,
    this.progress = 0,
    this.quality = 0,
    this.actualQuality = 0,
    this.error = '',
    this.lanPending = false,
    this.processingStage = '',
    this.processingProgress = 0,
    this.stopReason = '',
    this.errorCode = '',
    this.retryAt = 0,
    this.retryCount = 0,
    this.created = 0,
    this.revision = 0,
    this.archived = false,
    this.file = '',
  });
  final int created;
  final int revision;
  final bool archived;
  final String file;
  final String id;
  final Drama drama;
  final Episode episode;
  final String state;
  final int bytes;
  final int total;
  final double progress;
  final int quality;
  final int actualQuality;
  String get qualityLabel {
    if (actualQuality <= 0) {
      return quality > 0 ? '偏好 ${quality}P · 實際畫質未提供' : '';
    }
    if (quality > 0 && quality != actualQuality) {
      return '實際 ${actualQuality}P · 偏好 ${quality}P';
    }
    return '${actualQuality}P';
  }

  final bool lanPending;
  final String processingStage;
  final double processingProgress;
  final String error;
  final String stopReason, errorCode;
  final int retryAt, retryCount;
  bool get completed => state == 'completed';
  bool get active =>
      state == 'queued' ||
      state == 'downloading' ||
      state == 'waiting' ||
      state == 'processing';
  bool get resumable =>
      state == 'paused' || state == 'failed' || state == 'waiting';
  String get stateLabel => switch (state) {
    'waiting' => switch (stopReason) {
      'network' => '等待網路恢復',
      'metered' => '等待非計量網路',
      'charging' => '等待接上電源',
      'storage' => '等待釋出空間',
      'retry' => '等待自動重試（$retryCount/3）',
      'slow' => '等待高速連線（分區段續傳中）',
      _ => '等待下載條件資訊',
    },
    'queued' => '等待下載',
    'downloading' => '正在下載',
    'processing' =>
      processingStage.isEmpty
          ? '正在解密與封裝 MP4'
          : '正在$processingStage${processingProgress > 0 ? ' · ${(processingProgress * 100).toStringAsFixed(0)}%' : ''}',
    'paused' => stopReason == 'mp4_verify' ? '待核對後製結果' : '已暫停',
    'failed' => '下載失敗',
    'completed' => '已下載',
    'removing' => '正在取消',
    _ => '等待更新',
  };
  DownloadJob withEpisode(Episode value) => DownloadJob(
    id: id,
    drama: drama,
    episode: value,
    state: state,
    bytes: bytes,
    total: total,
    progress: progress,
    quality: quality,
    actualQuality: actualQuality,
    error: error,
    lanPending: lanPending,
    processingStage: processingStage,
    processingProgress: processingProgress,
    stopReason: stopReason,
    errorCode: errorCode,
    retryAt: retryAt,
    retryCount: retryCount,
    created: created,
    revision: revision,
    archived: archived,
    file: file,
  );

  factory DownloadJob.fromJson(Map<String, dynamic> value) => DownloadJob(
    id: value['id'] as String? ?? '',
    drama: Drama.fromJson(Map<String, dynamic>.from(value['drama'] as Map)),
    episode: Episode(
      Map<String, dynamic>.from(value['chapter'] as Map),
      intValue(value['index']),
    ),
    state: value['state'] as String? ?? 'failed',
    bytes: intValue(value['bytes']),
    total: intValue(value['total']),
    progress: ((value['progress'] as num?)?.toDouble() ?? 0).clamp(0, 1),
    quality: intValue(value['quality']),
    actualQuality: intValue(value['actualQuality']),
    error: value['error'] as String? ?? '',
    lanPending: value['lanPending'] == true,
    processingStage: value['processingStage'] as String? ?? '',
    processingProgress: ((value['processingProgress'] as num?)?.toDouble() ?? 0)
        .clamp(0, 1),
    stopReason: value['stopReason'] as String? ?? '',
    errorCode: value['errorCode'] as String? ?? '',
    retryAt: intValue(value['retryAt']),
    retryCount: intValue(value['retryCount']),
    created: intValue(value['created']),
    revision: intValue(value['revision']),
    archived: value['archived'] == true,
    file: value['file'] as String? ?? '',
  );
}

List<Map<String, dynamic>> readJsonList(String? value) {
  try {
    return (jsonDecode(value ?? '[]') as List)
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  } catch (_) {
    return [];
  }
}
