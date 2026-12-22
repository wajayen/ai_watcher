import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:watcher/models.dart';
import 'package:watcher/playback_track_preferences.dart';

import 'player_tracks_test.dart' show TrackPlayer;

void main() {
  const drama = Drama(id: 'd1', source: 'src', title: 't');
  final episode = Episode({'id': 'e1', 'currentEpisode': 3}, 3);
  PlaybackPlan plan(String session, {int route = 0}) => PlaybackPlan(
    url: 'https://media.test/$session.mp4',
    session: session,
    routeIndex: route,
    routeCount: 2,
  );
  ({TrackPlayer platform, Player player}) seedTracks(
    List<AudioTrack> audio,
    List<SubtitleTrack> subtitles,
  ) {
    final platform = TrackPlayer();
    platform.state = platform.state.copyWith(
      tracks: Tracks(audio: audio, subtitle: subtitles),
    );
    return (platform: platform, player: Player(platformPlayer: platform));
  }

  test(
    'fallback reselects audio by language and keeps built-in subtitle',
    () async {
      final seeded = seedTracks(
        [AudioTrack('1', 'Chinese', 'zh'), AudioTrack('2', 'English', 'en')],
        [SubtitleTrack('3', 'Traditional', 'zh')],
      );
      final preferences = PlaybackTrackPreferences();
      preferences.capture(
        seeded.player,
        plan('route-0'),
        drama,
        episode,
        audio: seeded.platform.state.tracks.audio[0],
        subtitle: seeded.platform.state.tracks.subtitle[0],
      );
      await preferences.apply(
        seeded.player,
        plan('route-1', route: 1),
        drama,
        episode,
      );
      expect(seeded.platform.selectedAudio.last.id, '1');
      expect(seeded.platform.selectedSubtitles.last.id, '3');
    },
  );

  test(
    'external subtitle survives a new session for the same episode',
    () async {
      final seeded = seedTracks([], []);
      final preferences = PlaybackTrackPreferences();
      preferences.capture(
        seeded.player,
        plan('route-0'),
        drama,
        episode,
        subtitle: SubtitleTrack.data('00:01 subtitle', title: 'ext'),
      );
      await preferences.apply(
        seeded.player,
        plan('route-2', route: 1),
        drama,
        episode,
      );
      expect(seeded.platform.selectedSubtitles.single.id, '00:01 subtitle');
    },
  );

  test('muted audio and disabled subtitles are reapplied', () async {
    final seeded = seedTracks([AudioTrack('1', 'Chinese', 'zh')], []);
    final preferences = PlaybackTrackPreferences();
    preferences.capture(
      seeded.player,
      plan('route-0'),
      drama,
      episode,
      audio: AudioTrack.no(),
      subtitle: SubtitleTrack.no(),
    );
    await preferences.apply(
      seeded.player,
      plan('route-1', route: 1),
      drama,
      episode,
    );
    expect(seeded.platform.selectedAudio.single.id, 'no');
    expect(seeded.platform.selectedSubtitles.single.id, 'no');
  });

  test('different episode content drops previous built-in tracks', () async {
    final seeded = seedTracks(
      [AudioTrack('1', 'Chinese', 'zh'), AudioTrack('2', 'English', 'en')],
      [SubtitleTrack('3', 'Traditional', 'zh')],
    );
    final preferences = PlaybackTrackPreferences();
    preferences.capture(
      seeded.player,
      plan('route-0'),
      drama,
      episode,
      audio: seeded.platform.state.tracks.audio[0],
    );
    final other = Episode({'id': 'e2', 'currentEpisode': 4}, 4);
    await preferences.apply(
      seeded.player,
      plan('route-1', route: 1),
      drama,
      other,
    );
    expect(seeded.platform.selectedAudio, isEmpty);
    expect(seeded.platform.selectedSubtitles, isEmpty);
  });

  test('same session reuses the stored track index', () async {
    final seeded = seedTracks([
      AudioTrack('1', 'A', 'zh'),
      AudioTrack('2', 'B', 'zh'),
    ], []);
    final preferences = PlaybackTrackPreferences();
    preferences.capture(
      seeded.player,
      plan('route-0'),
      drama,
      episode,
      audio: seeded.platform.state.tracks.audio[1],
    );
    await preferences.apply(seeded.player, plan('route-0'), drama, episode);
    expect(seeded.platform.selectedAudio.single.id, '2');
  });
}
