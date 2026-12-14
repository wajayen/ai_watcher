import 'dart:convert';

import 'package:test/test.dart';

import 'package:dart_cast/src/protocols/chromecast/cast_media_channel.dart';

void main() {
  group('CastMediaChannel', () {
    test(
      'builds buffered HLS LOAD with playback position and explicit tracks',
      () {
        final channel = CastMediaChannel();
        final payload =
            jsonDecode(
                  channel.buildLoad(
                    contentId:
                        'https://proxy.example/stream/session/master.m3u8',
                    contentType: 'application/x-mpegurl',
                    title: '合成劇集',
                    startPosition: 12.5,
                    activeTrackIds: const [2],
                  ),
                )
                as Map<String, dynamic>;

        expect(payload['type'], 'LOAD');
        expect(payload['autoplay'], isTrue);
        expect(payload['currentTime'], 12.5);
        expect(payload['activeTrackIds'], [2]);
        expect(payload['media']['streamType'], 'BUFFERED');
        expect(payload['media']['contentType'], 'application/x-mpegurl');
        expect(payload['media']['metadata']['title'], '合成劇集');
      },
    );

    test('parses receiver timeline, volume, and queue identity', () {
      final status = CastMediaChannel.parseMediaStatus({
        'status': [
          {
            'mediaSessionId': 7,
            'playerState': 'IDLE',
            'idleReason': 'FINISHED',
            'currentTime': 82.0,
            'media': {'duration': 83.0},
            'volume': {'level': 0.35, 'muted': false},
            'currentItemId': 4,
            'items': [
              {
                'itemId': 4,
                'customData': {'episode': 8},
              },
            ],
          },
        ],
      });

      expect(status?.mediaSessionId, 7);
      expect(status?.playerState, 'IDLE');
      expect(status?.idleReason, 'FINISHED');
      expect(status?.currentTime, 82.0);
      expect(status?.duration, 83.0);
      expect(status?.volumeLevel, 0.35);
      expect(status?.currentItemId, 4);
      expect(status?.items?.single.customData?['episode'], 8);
    });
  });
}
