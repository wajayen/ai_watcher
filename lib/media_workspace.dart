import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as path;

class MediaWorkspaceSweep {
  const MediaWorkspaceSweep(this.scanned, this.removed, this.duration);
  final int scanned, removed;
  final Duration duration;
}

Future<MediaWorkspaceSweep> cleanMediaWorkspace(
  Directory root, {
  required void Function() check,
}) async {
  final clock = Stopwatch()..start();
  var scanned = 0, removed = 0;
  await for (final entry in root.list(followLinks: false)) {
    check();
    scanned++;
    if (entry is Directory &&
        path.basename(entry.path).startsWith('.media-work-')) {
      await entry.delete(recursive: true);
      removed++;
    }
    if (scanned % 128 == 0) await Future<void>.delayed(Duration.zero);
  }
  return MediaWorkspaceSweep(scanned, removed, clock.elapsed);
}
