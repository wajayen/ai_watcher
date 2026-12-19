import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/local_backup_codec.dart';

void main() {
  test('backup stream accepts split UTF-8 without a declared length', () async {
    const content = '{"title":"測試"}';
    final bytes = utf8.encode(content);
    final output = await LocalBackupCodec.read(
      Stream.fromIterable(bytes.map((byte) => [byte])),
      isCurrent: () => true,
    );
    expect(output, content);
  });

  test('backup stream stops at the first chunk beyond the limit', () async {
    var readPastLimit = false;
    var closed = false;
    Stream<List<int>> growingFile() async* {
      try {
        yield Uint8List(LocalBackupCodec.byteLimit);
        yield [0];
        readPastLimit = true;
        yield [0];
      } finally {
        closed = true;
      }
    }

    await expectLater(
      LocalBackupCodec.read(growingFile(), isCurrent: () => true),
      throwsFormatException,
    );
    expect(readPastLimit, isFalse);
    expect(closed, isTrue);
  });

  test('backup stream stops when the screen or profile changes', () async {
    var current = true;
    var closed = false;
    Stream<List<int>> file() async* {
      try {
        yield [123];
        current = false;
        yield [125];
        fail('read continued after the context changed');
      } finally {
        closed = true;
      }
    }

    expect(
      await LocalBackupCodec.read(file(), isCurrent: () => current),
      isNull,
    );
    expect(closed, isTrue);
  });
}
