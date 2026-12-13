import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/diagnostic_journal.dart';
import 'package:watcher/diagnostic_redactor.dart';

void main() {
  test(
    'journal bounds queued bytes, rotates files and redacts nested credentials',
    () async {
      final root = await Directory.systemTemp.createTemp('watcher-journal-');
      final journal = DiagnosticJournal(
        File('${root.path}/events.log'),
        maxFileBytes: 2048,
        maxQueueBytes: 2048,
        maxEntries: 8,
        delay: const Duration(hours: 1),
      );
      try {
        for (var i = 0; i < 1000; i++) {
          journal.add({
            'event': 'synthetic-$i',
            'message': 'Bearer secret-value',
            'metrics': {
              'accessToken': 'hidden-token',
              'url': 'https://user:pass@example.test/file?token=hidden-query',
            },
          });
          expect(journal.queuedBytes, lessThanOrEqualTo(2048));
          expect(journal.queuedEntries, lessThanOrEqualTo(8));
        }
        expect(journal.dropped, greaterThan(0));
        await journal.flush();
        final persisted = await journal.file.readAsString();
        for (final secret in ['secret-value', 'hidden-token', 'hidden-query']) {
          expect(persisted, isNot(contains(secret)));
        }
        expect(persisted, contains('[redacted]'));
        for (var i = 0; i < 30; i++) {
          journal.add({
            'event': 'rotation-$i',
            'message': 'synthetic ${'x' * 180}',
          });
          await journal.flush();
        }
        final files = await root.list().where((file) => file is File).toList();
        expect(files, hasLength(2));
        for (final file in files.cast<File>()) {
          expect(await file.length(), lessThanOrEqualTo(2048));
          final text = await file.readAsString();
          expect(text, isNot(contains('secret-value')));
          expect(text, isNot(contains('hidden-token')));
          expect(text, isNot(contains('hidden-query')));
        }
        final restarted = DiagnosticJournal(journal.file);
        final recent = await restarted.readRecent();
        expect(recent.last['event'], 'rotation-29');
        expect(recent.length, lessThanOrEqualTo(64));
      } finally {
        await journal.flush();
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'read tolerates interrupted final writes and sanitizes legacy content',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-journal-read-',
      );
      final file = File('${root.path}/events.log');
      try {
        await file.writeAsString(
          '${jsonEncode({'event': 'old', 'token': 'legacy-secret'})}\n{"interrupted":',
        );
        final recent = await DiagnosticJournal(file).readRecent();
        expect(recent, hasLength(1));
        expect(recent.single['token'], '[redacted]');
      } finally {
        await root.delete(recursive: true);
      }
    },
  );
  for (final current in [null, '', '{"interrupted":', '{"event":"new"}\n']) {
    test('recovers rotated history with current=$current', () async {
      final root = await Directory.systemTemp.createTemp('watcher-rotation-');
      final file = File('${root.path}/events.log');
      try {
        await File('${file.path}.previous').writeAsString(
          '${jsonEncode({'event': 'old', 'token': 'legacy-secret'})}\n',
        );
        if (current != null) await file.writeAsString(current);
        final recent = await DiagnosticJournal(file).readRecent();
        expect(
          recent.map((event) => event['event']),
          current == '{"event":"new"}\n' ? ['old', 'new'] : ['old'],
        );
        expect(recent.first['token'], '[redacted]');
        expect(jsonEncode(recent), isNot(contains('legacy-secret')));
      } finally {
        await root.delete(recursive: true);
      }
    });
  }
  test('combined history keeps the newest 64 in append order', () async {
    final root = await Directory.systemTemp.createTemp('watcher-history-');
    final file = File('${root.path}/events.log');
    try {
      String entries(int start, int end) {
        final lines = [
          for (var i = start; i < end; i++)
            jsonEncode({'event': i, 'time': 100 - i}),
        ];
        return '${lines.join('\n')}\n';
      }

      await File('${file.path}.previous').writeAsString(entries(0, 40));
      await file.writeAsString(entries(40, 70));
      final recent = await DiagnosticJournal(file).readRecent();
      expect(
        recent.map((event) => event['event']),
        List.generate(64, (i) => i + 6),
      );
    } finally {
      await root.delete(recursive: true);
    }
  });
  test(
    'write failure is nonfatal and recovers after storage becomes usable',
    () async {
      final root = await Directory.systemTemp.createTemp(
        'watcher-journal-failure-',
      );
      final blocked = File('${root.path}/blocked');
      await blocked.writeAsString('synthetic obstacle');
      final journal = DiagnosticJournal(File('${blocked.path}/events.log'));
      try {
        journal.add({'event': 'failed'});
        await journal.flush();
        expect(journal.writeFailed, isTrue);
        expect(journal.dropped, 1);
        await blocked.delete();
        journal.add({'event': 'recovered'});
        await journal.flush();
        expect(journal.writeFailed, isFalse);
        expect((await journal.readRecent()).single['event'], 'recovered');
      } finally {
        await journal.flush();
        await root.delete(recursive: true);
      }
    },
  );
  test(
    'redaction bounds wide structures and drops oversized secret text safely',
    () {
      final wide = {
        for (var i = 0; i < 1000; i++) '$i': List.filled(1000, 'synthetic'),
      };
      final safe = DiagnosticRedactor.value(wide) as Map;
      expect(safe.length, lessThanOrEqualTo(64));
      final oversized = '{"token":"${'secret' * 10000}"}';
      expect(DiagnosticRedactor.message(oversized), isNot(contains('secret')));
      expect(
        DiagnosticRedactor.message('Authorization: Bearer credentials'),
        isNot(contains('credentials')),
      );
    },
  );
}
