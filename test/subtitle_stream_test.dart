import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/subtitle_import.dart';

void main() {
  test('stream accepts unknown size and exactly the byte limit', () async {
    final bytes = Uint8List(subtitleImportLimit)
      ..fillRange(0, subtitleImportLimit, 32);
    bytes.setAll(0, utf8.encode('WEBVTT\n\n'));
    final text = await readSubtitle(Stream.value(bytes));
    expect(text!.length, subtitleImportLimit);
    expect(text, startsWith('WEBVTT'));
  });
  test('oversize stream cancels before reading remaining chunks', () async {
    var produced = 0;
    var cancelled = false;
    Stream<List<int>> chunks() async* {
      try {
        for (var i = 0; i < 10; i++) {
          produced++;
          yield Uint8List(subtitleImportLimit ~/ 2);
        }
      } finally {
        cancelled = true;
      }
    }

    await expectLater(readSubtitle(chunks()), throwsFormatException);
    expect(produced, 3);
    expect(cancelled, isTrue);
  });
  test('producer buffer reuse cannot change already collected bytes', () async {
    final bytes = Uint8List.fromList(utf8.encode('WEBVTT\n\nfirst'));
    Stream<List<int>> chunks() async* {
      yield bytes;
      bytes.fillRange(0, bytes.length, 120);
      yield utf8.encode('second');
    }

    expect(await readSubtitle(chunks()), 'WEBVTT\n\nfirstsecond');
  });
  test('media change cancels reading without returning subtitles', () async {
    var current = true;
    var cancelled = false;
    var produced = 0;
    Stream<List<int>> chunks() async* {
      try {
        produced++;
        yield utf8.encode('WEBVTT\n');
        current = false;
        produced++;
        yield utf8.encode('stale');
        produced++;
        yield utf8.encode('unread');
      } finally {
        cancelled = true;
      }
    }

    expect(await readSubtitle(chunks(), isCurrent: () => current), isNull);
    expect(cancelled, isTrue);
    expect(produced, 2);
  });
  test('already stale import never subscribes to the stream', () async {
    var subscribed = false;
    Stream<List<int>> chunks() async* {
      subscribed = true;
      yield utf8.encode('WEBVTT');
    }

    expect(await readSubtitle(chunks(), isCurrent: () => false), isNull);
    expect(subscribed, isFalse);
  });
  test('stream rejects malformed encoding and empty content', () async {
    for (final bytes in [
      <int>[],
      [0xff],
      utf8.encode('<html>invalid</html>'),
    ]) {
      await expectLater(
        readSubtitle(Stream.value(bytes)),
        throwsFormatException,
      );
    }
  });
  test(
    'file growth after length check is bounded during actual reading',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-subtitle-growth-',
      );
      try {
        final file = File('${root.path}/synthetic.vtt');
        await file.writeAsString('WEBVTT\n\nshort');
        final checked = await file.length();
        expect(checked, lessThan(subtitleImportLimit));
        await file.writeAsBytes(Uint8List(subtitleImportLimit + 1024 * 1024));
        var read = 0;
        await expectLater(
          readSubtitle(
            file.openRead().map((chunk) {
              read += chunk.length;
              return chunk;
            }),
          ),
          throwsFormatException,
        );
        expect(read, greaterThan(subtitleImportLimit));
        expect(read, lessThan(await file.length()));
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
}
