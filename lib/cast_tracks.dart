import 'dart:convert';
import 'package:dart_cast/dart_cast.dart';
import 'package:media_kit/media_kit.dart' as mk;
import 'media_pipeline.dart';
import 'subtitle_import.dart';
import 'models.dart';

String castContentIdentity(Drama drama, Episode episode) =>
    jsonEncode([drama.source, drama.id, episode.identity]);

class CastTrackChoice {
  const CastTrackChoice(this.index, {this.language = '', this.title = ''});
  final int index;
  final String language, title;

  int resolve(List<Map<String, dynamic>> streams, bool sameSource) {
    if (sameSource && index >= 0 && index < streams.length) return index;
    if (sameSource) {
      if (streams.isNotEmpty) {
        CastLogger.warning('投放軌道索引 $index 越界，自動改用第 1 條軌道');
        return 0;
      }
      throw StateError('選取的軌道已不存在，請重新選擇');
    }
    String lang(String value) => switch (value.trim().toLowerCase()) {
      'eng' => 'en',
      'jpn' => 'ja',
      'zho' || 'chi' => 'zh',
      'fra' || 'fre' => 'fr',
      'deu' || 'ger' => 'de',
      'und' => '',
      final value => value,
    };
    String tag(Map<String, dynamic> stream, String name) =>
        ((stream['tags'] as Map?)?[name] as String? ?? '').trim().toLowerCase();
    var matches = List.generate(streams.length, (i) => i);
    if (lang(language).isNotEmpty) {
      matches = matches
          .where((i) => lang(tag(streams[i], 'language')) == lang(language))
          .toList();
      if (matches.length == 1) return matches.single;
    }
    if (title.trim().isNotEmpty) {
      matches = matches
          .where((i) => tag(streams[i], 'title') == title.trim().toLowerCase())
          .toList();
      if (matches.length == 1) return matches.single;
    }
    if (lang(language).isEmpty &&
        title.trim().isEmpty &&
        streams.length == 1 &&
        index == 0) {
      return 0;
    }
    throw StateError('下載版本的音軌或字幕無法唯一對應，請選擇自動音軌或重新選擇字幕');
  }
}

class CastResolvedTracks {
  const CastResolvedTracks(this.audio, this.subtitle);
  final int? audio, subtitle;
}

class CastTrackSelection {
  const CastTrackSelection({
    this.sourceSession = '',
    this.contentID = '',
    this.sourceRouteIndex = 0,
    this.audio,
    this.subtitle,
    this.externalSubtitle,
    this.mute = false,
    this.subtitlesOff = false,
  });
  final String sourceSession, contentID;
  final int sourceRouteIndex;
  final CastTrackChoice? audio, subtitle;
  final String? externalSubtitle;
  final bool mute, subtitlesOff;
  bool get requiresPreparation =>
      audio != null ||
      subtitle != null ||
      externalSubtitle != null ||
      mute ||
      subtitlesOff;

  factory CastTrackSelection.capture(
    mk.Player player,
    String session, {
    required String contentID,
    int routeIndex = 0,
    mk.AudioTrack? selectedAudio,
    mk.SubtitleTrack? selectedSubtitle,
  }) {
    final a = selectedAudio ?? player.state.track.audio;
    final s = selectedSubtitle ?? player.state.track.subtitle;
    final audio = player.state.tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subtitles = player.state.tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no' && !t.data && !t.uri)
        .toList();
    final ai = audio.indexWhere((t) => t.id == a.id);
    final si = subtitles.indexWhere((t) => t.id == s.id);
    if (s.uri) throw StateError('請先使用匯入字幕功能載入文字字幕');
    if (s.data && utf8.encode(s.id).length >= subtitleImportLimit) {
      throw const FormatException('字幕檔案過大');
    }
    return CastTrackSelection(
      sourceSession: session,
      contentID: contentID,
      sourceRouteIndex: routeIndex,
      audio: ai < 0
          ? null
          : CastTrackChoice(
              ai,
              language: a.language ?? '',
              title: a.title ?? '',
            ),
      subtitle: si < 0
          ? null
          : CastTrackChoice(
              si,
              language: s.language ?? '',
              title: s.title ?? '',
            ),
      externalSubtitle: s.data ? s.id : null,
      mute: a.id == 'no',
      subtitlesOff: s.id == 'no',
    );
  }

  CastTrackSelection forPlan(String session, {required String contentID}) =>
      externalSubtitle == null ||
          this.contentID.isNotEmpty && this.contentID == contentID
      ? this
      : CastTrackSelection(
          sourceSession: sourceSession,
          sourceRouteIndex: sourceRouteIndex,
          contentID: contentID,
          audio: audio,
          mute: mute,
          subtitlesOff: true,
        );

  CastResolvedTracks resolve(
    MediaProbe probe,
    String session, {
    int routeIndex = 0,
  }) {
    final sameMedia =
        sourceSession == session && sourceRouteIndex == routeIndex;
    final a = audio?.resolve(probe.audioTracks, sameMedia);
    final s = subtitle?.resolve(probe.subtitles, sameMedia);
    if (s != null &&
        !{
          'subrip',
          'srt',
          'ass',
          'ssa',
          'webvtt',
          'mov_text',
          'text',
        }.contains(probe.subtitles[s]['codec_name'])) {
      throw StateError('選取的圖片或不支援字幕無法投放，請選擇文字字幕或關閉字幕');
    }
    return CastResolvedTracks(a, s);
  }
}
