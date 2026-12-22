import 'package:media_kit/media_kit.dart' as mk;
import 'cast_tracks.dart';
import 'models.dart';
import 'subtitle_import.dart';

class PlaybackTrackPreferences {
  PlaybackTrackPreferences({
    CastTrackSelection initial = const CastTrackSelection(),
  }) : _selection = initial;
  final importBudget = SubtitleImportBudget();
  CastTrackSelection _selection;

  void capture(
    mk.Player player,
    PlaybackPlan plan,
    Drama drama,
    Episode episode, {
    mk.AudioTrack? audio,
    mk.SubtitleTrack? subtitle,
  }) {
    _selection = CastTrackSelection.capture(
      player,
      plan.session,
      contentID: castContentIdentity(drama, episode),
      routeIndex: plan.routeIndex,
      selectedAudio: audio,
      selectedSubtitle: subtitle,
    );
  }

  CastTrackSelection forPlan(PlaybackPlan plan, Drama drama, Episode episode) =>
      _selection.forPlan(
        plan.session,
        contentID: castContentIdentity(drama, episode),
      );

  Future<void> apply(
    mk.Player player,
    PlaybackPlan plan,
    Drama drama,
    Episode episode,
  ) async {
    final contentID = castContentIdentity(drama, episode);
    final selection = _selection.forPlan(plan.session, contentID: contentID);
    if (!selection.requiresPreparation) return;
    if (selection.contentID.isNotEmpty && selection.contentID != contentID) {
      return;
    }
    final tracks = player.state.tracks;
    final audio = tracks.audio
        .where((t) => t.id != 'auto' && t.id != 'no')
        .toList();
    final subtitles = tracks.subtitle
        .where((t) => t.id != 'auto' && t.id != 'no' && !t.data && !t.uri)
        .toList();
    if (selection.mute) {
      await player.setAudioTrack(mk.AudioTrack.no());
    } else if (selection.audio != null) {
      final target = _matchAudio(
        audio,
        selection.audio!,
        plan.session,
        selection.sourceSession,
      );
      if (target != null) await player.setAudioTrack(target);
    }
    if (selection.subtitlesOff) {
      await player.setSubtitleTrack(mk.SubtitleTrack.no());
    } else if (selection.externalSubtitle != null) {
      await player.setSubtitleTrack(
        mk.SubtitleTrack.data(selection.externalSubtitle!, title: '外掛字幕'),
      );
    } else if (selection.subtitle != null) {
      final target = _matchSubtitle(
        subtitles,
        selection.subtitle!,
        plan.session,
        selection.sourceSession,
      );
      if (target != null) await player.setSubtitleTrack(target);
    }
  }

  mk.AudioTrack? _matchAudio(
    List<mk.AudioTrack> tracks,
    CastTrackChoice choice,
    String currentSession,
    String sourceSession,
  ) {
    final language = choice.language.trim().toLowerCase();
    if (language.isNotEmpty) {
      final matches = tracks
          .where((t) => (t.language ?? '').trim().toLowerCase() == language)
          .toList();
      if (matches.length == 1) return matches.single;
    }
    final title = choice.title.trim();
    if (title.isNotEmpty) {
      final matches = tracks
          .where((t) => (t.title ?? '').trim() == title)
          .toList();
      if (matches.length == 1) return matches.single;
    }
    if (currentSession == sourceSession &&
        choice.index >= 0 &&
        choice.index < tracks.length) {
      return tracks[choice.index];
    }
    return null;
  }

  mk.SubtitleTrack? _matchSubtitle(
    List<mk.SubtitleTrack> tracks,
    CastTrackChoice choice,
    String currentSession,
    String sourceSession,
  ) {
    final language = choice.language.trim().toLowerCase();
    if (language.isNotEmpty) {
      final matches = tracks
          .where((t) => (t.language ?? '').trim().toLowerCase() == language)
          .toList();
      if (matches.length == 1) return matches.single;
    }
    final title = choice.title.trim();
    if (title.isNotEmpty) {
      final matches = tracks
          .where((t) => (t.title ?? '').trim() == title)
          .toList();
      if (matches.length == 1) return matches.single;
    }
    if (currentSession == sourceSession &&
        choice.index >= 0 &&
        choice.index < tracks.length) {
      return tracks[choice.index];
    }
    return null;
  }
}
