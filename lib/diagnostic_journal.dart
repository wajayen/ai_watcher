import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'diagnostic_redactor.dart';

class DiagnosticJournal {
  DiagnosticJournal(
    this.file, {
    this.maxFileBytes = 1024 * 1024,
    this.maxQueueBytes = 128 * 1024,
    this.maxEntries = 128,
    this.delay = const Duration(milliseconds: 200),
  }) {
    if (maxFileBytes < 1024 || maxQueueBytes < 1024 || maxEntries < 1) {
      throw ArgumentError('診斷容量無效');
    }
  }
  final File file;
  final int maxFileBytes, maxQueueBytes, maxEntries;
  final Duration delay;
  final _queue = Queue<List<int>>();
  int _queuedBytes = 0;
  int dropped = 0;
  bool writeFailed = false;
  Timer? _timer;
  Future<void>? _writing;
  int get queuedBytes => _queuedBytes;
  int get queuedEntries => _queue.length;

  void add(Map<String, Object?> event) {
    final safe = DiagnosticRedactor.value(event) as Map;
    var bytes = utf8.encode('${jsonEncode(safe)}\n');
    if (bytes.length > min(8192, maxFileBytes ~/ 4)) {
      bytes = utf8.encode(
        '${jsonEncode({'event': 'diagnostic_truncated', 'time': '${safe['time']}'.substring(0, min(32, '${safe['time']}'.length)), 'originalEvent': '${safe['event']}'.substring(0, min(60, '${safe['event']}'.length)), 'truncated': true})}\n',
      );
    }
    while (_queue.isNotEmpty &&
        (_queue.length >= maxEntries ||
            _queuedBytes + bytes.length > maxQueueBytes)) {
      _queuedBytes -= _queue.removeFirst().length;
      dropped++;
    }
    if (bytes.length > maxQueueBytes) {
      dropped++;
      return;
    }
    _queue.add(bytes);
    _queuedBytes += bytes.length;
    _timer ??= Timer(delay, () {
      _timer = null;
      unawaited(flush());
    });
  }

  Future<void> flush() {
    _timer?.cancel();
    _timer = null;
    return _writing ??= _write().whenComplete(() {
      _writing = null;
    });
  }

  Future<void> _write() async {
    var writingEntries = 0;
    try {
      await file.parent.create(recursive: true);
      while (_queue.isNotEmpty) {
        final batch = <int>[];
        while (_queue.isNotEmpty &&
            batch.length + _queue.first.length <=
                min(65536, maxFileBytes ~/ 2)) {
          final entry = _queue.removeFirst();
          _queuedBytes -= entry.length;
          batch.addAll(entry);
          writingEntries++;
        }
        if (batch.isEmpty) {
          _queuedBytes -= _queue.removeFirst().length;
          dropped++;
          continue;
        }
        if (await file.exists() &&
            await file.length() + batch.length > maxFileBytes) {
          final previous = File('${file.path}.previous');
          if (await previous.exists()) await previous.delete();
          if (await file.length() > maxFileBytes) {
            await file.delete();
          } else {
            await file.rename(previous.path);
          }
        }
        await file.writeAsBytes(batch, mode: FileMode.append, flush: true);
        writingEntries = 0;
        writeFailed = false;
      }
    } catch (_) {
      writeFailed = true;
      dropped += writingEntries + _queue.length;
      _queue.clear();
      _queuedBytes = 0;
    }
  }

  Future<List<Map<String, Object?>>> readRecent() async {
    final events = <Map<String, Object?>>[];
    for (final target in [file, File('${file.path}.previous')]) {
      events.addAll(await _readRecentFile(target, 64 - events.length));
      if (events.length == 64) break;
    }
    return events.reversed.toList();
  }

  Future<List<Map<String, Object?>>> _readRecentFile(
    File target,
    int limit,
  ) async {
    try {
      final reader = await target.open();
      late List<int> bytes;
      var offset = 0;
      try {
        final length = await reader.length();
        offset = max(0, length - 128 * 1024);
        await reader.setPosition(offset);
        bytes = await reader.read(length - offset);
      } finally {
        await reader.close();
      }
      var lines = const LineSplitter().convert(
        utf8.decode(bytes, allowMalformed: true),
      );
      if (offset > 0 && lines.isNotEmpty) lines = lines.skip(1).toList();
      final events = <Map<String, Object?>>[];
      for (final line in lines.reversed) {
        if (events.length == limit) break;
        if (line.length > 16384) continue;
        try {
          final value = jsonDecode(line);
          if (value is Map) {
            events.add(
              Map<String, Object?>.from(DiagnosticRedactor.value(value) as Map),
            );
          }
        } on FormatException {
          continue;
        }
      }
      return events;
    } catch (_) {
      return [];
    }
  }
}
