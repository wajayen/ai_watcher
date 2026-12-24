import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/subtitle_asr.dart';

void main() {
  test('formats SRT timestamps with millisecond precision', () {
    expect(formatSrtTime(Duration.zero), '00:00:00,000');
    expect(formatSrtTime(const Duration(milliseconds: 372500)), '00:06:12,500');
    expect(formatSrtTime(const Duration(hours: 1, minutes: 5, seconds: 9)), '01:05:09,000');
  });

  test('builds SRT from ASR segments and drops empty ones', () {
    final text = segmentsToSrt(<dynamic>[
      {'start': 0.5, 'end': 2.25, 'text': '第一句'},
      {'start': 3, 'end': 4, 'text': '  '},
      'not a map',
      {'start': 5, 'end': 6.4, 'text': '第二句'},
    ]);
    expect(
      text,
      '1\n00:00:00,500 --> 00:00:02,250\n第一句\n\n2\n00:00:05,000 --> 00:00:06,400\n第二句\n\n',
    );
  });

  test('rejects oversized audio before upload', () async {
    final directory = await Directory.systemTemp.createTemp('watcher-asr');
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/audio.bin');
    await file.writeAsBytes(List.filled(asrAudioLimit + 1, 0));
    await expectLater(
      generateAsrSubtitle(file.path, apiUrl: 'https://api.example.com', apiKey: 'sk-test', model: 'whisper-1'),
      throwsA(isA<FormatException>()),
    );
  });
}
