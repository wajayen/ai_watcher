import 'dart:convert';

import 'models.dart';

abstract final class WatchHistory {
  static const limit = 300;

  static Map<String, WatchEntry> decode(String? raw) {
    final entries = <String, WatchEntry>{};
    for (final row in readJsonList(raw)) {
      try {
        final entry = WatchEntry.fromJson(row);
        entries[entry.drama.id] = entry;
      } catch (_) {}
    }
    return entries;
  }

  static String encode(Iterable<WatchEntry> entries) =>
      jsonEncode(entries.map((entry) => entry.toJson()).toList());

  static String encodeRecent(Iterable<WatchEntry> entries) =>
      encode(recent(entries).take(limit));

  static List<WatchEntry> recent(Iterable<WatchEntry> entries) =>
      entries.toList()..sort((a, b) => b.updatedAt.compareTo(a.updatedAt));

  static WatchEntry withDrama(WatchEntry entry, Drama drama) => WatchEntry(
    drama: drama,
    episode: entry.episode,
    episodeId: entry.episodeId,
    sequenceOrder: entry.sequenceOrder,
    sequenceCount: entry.sequenceCount,
    sequenceRevision: entry.sequenceRevision,
    position: entry.position,
    duration: entry.duration,
    updatedAt: entry.updatedAt,
  );
}
