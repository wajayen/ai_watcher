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
}
