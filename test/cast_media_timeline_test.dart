import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/cast_media_timeline.dart';

void main() {
  group('CastMediaTimeline', () {
    test('uses the remaining duration for transformed media', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: const Duration(seconds: 30),
          duration: const Duration(seconds: 100),
          transformed: true,
        );

      expect(timeline.startPosition, Duration.zero);
      expect(timeline.duration(Duration.zero), const Duration(seconds: 70));
      expect(
        timeline.assessFinished(
          finished: true,
          position: const Duration(seconds: 69),
          duration: Duration.zero,
        ),
        CastFinishAssessment.completed,
      );
    });

    test('rejects receiver completion reported well before media end', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: Duration.zero,
          duration: const Duration(seconds: 90),
          transformed: false,
        );

      expect(
        timeline.assessFinished(
          finished: true,
          position: const Duration(seconds: 32),
          duration: const Duration(seconds: 90),
        ),
        CastFinishAssessment.premature,
      );
    });

    test('estimates position from elapsed playback time', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: Duration.zero,
          duration: const Duration(minutes: 2),
          transformed: false,
        );
      final start = DateTime.utc(2026, 12, 5);

      timeline.observe(
        position: const Duration(seconds: 5),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start,
      );

      expect(
        timeline.position(
          Duration.zero,
          now: start.add(const Duration(seconds: 8)),
        ),
        const Duration(seconds: 13),
      );
    });

    test('ignores stale receiver progress briefly after seek', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: Duration.zero,
          duration: const Duration(minutes: 2),
          transformed: false,
        );
      final start = DateTime.utc(2026, 12, 5);
      timeline.seek(const Duration(seconds: 40), playing: false, now: start);

      expect(
        timeline.position(
          const Duration(seconds: 4),
          now: start.add(const Duration(seconds: 2)),
        ),
        const Duration(seconds: 40),
      );
      expect(
        timeline.position(
          const Duration(seconds: 40),
          now: start.add(const Duration(seconds: 3)),
        ),
        const Duration(seconds: 40),
      );
    });

    test('compensates receiver audio clock drift', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: Duration.zero,
          duration: const Duration(minutes: 2),
          transformed: false,
        );
      final start = DateTime.utc(2026, 12, 5);

      timeline.observe(
        position: const Duration(seconds: 1),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start,
      );
      timeline.observe(
        position: const Duration(microseconds: 2750000),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start.add(const Duration(seconds: 1)),
      );

      expect(timeline.audioClockOffset, const Duration(microseconds: 750000));
      expect(
        timeline.position(
          Duration.zero,
          now: start.add(const Duration(seconds: 3)),
        ),
        const Duration(microseconds: 5500000),
      );
    });

    test('clears audio clock offset after a seek', () {
      final timeline = CastMediaTimeline()
        ..beginMedia(
          position: Duration.zero,
          duration: const Duration(minutes: 2),
          transformed: false,
        );
      final start = DateTime.utc(2026, 12, 5);
      timeline.observe(
        position: const Duration(seconds: 1),
        duration: const Duration(minutes: 2),
        playing: true,
        now: start,
      );
      expect(timeline.audioClockOffset, greaterThan(Duration.zero));

      timeline.seek(const Duration(seconds: 60), playing: true, now: start);
      expect(timeline.audioClockOffset, Duration.zero);
    });
  });
}
