import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/download_mp4_worker.dart';
import 'fixtures.dart';
import 'media_library_test.dart' show ProcessMediaExecutor;

class VerificationRepository extends FixtureRepository {
  VerificationRepository(this.file);
  final String file;
  final commands = <String>[];
  @override
  bool get supportsDownloads => true;
  @override
  Future<Map<String, dynamic>> claimNextDownloadMP4() async => {
    'id': 'synthetic',
    'session': 'synthetic-session',
    'input': file,
    'output': file,
    'verifyInput': file,
    'duration': 3,
    'recovering': true,
  };
  @override
  Future<Map<String, dynamic>> downloadMP4(
    String command, {
    required String id,
    String session = '',
  }) async {
    commands.add(command);
    return command == 'commit' ? {'completed': true} : {'active': true};
  }
}

void main() {
  var available = false;
  try {
    available = Process.runSync('ffmpeg', ['-version']).exitCode == 0;
  } catch (_) {}
  for (final damage in ['none', 'video-middle', 'video-end', 'second-audio']) {
    test('MP4 publication verifies $damage through the entire media', () async {
      final dir = await Directory.systemTemp.createTemp('watcher-verify-');
      try {
        final file = File('${dir.path}/synthetic.mp4');
        final executor = ProcessMediaExecutor();
        await executor.run([
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=160x90:rate=25:duration=3',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=440:duration=3',
          '-f',
          'lavfi',
          '-i',
          'sine=frequency=880:duration=3',
          '-map',
          '0:v',
          '-map',
          '1:a',
          '-map',
          '2:a',
          '-c:v',
          'libx264',
          '-c:a',
          'aac',
          '-movflags',
          '+faststart',
          file.path,
        ]);
        if (damage != 'none') {
          final selector = damage == 'second-audio' ? 'a:1' : 'v:0';
          final packets =
              jsonDecode(
                    (await Process.run('ffprobe', [
                          '-v',
                          'error',
                          '-select_streams',
                          selector,
                          '-show_packets',
                          '-of',
                          'json',
                          file.path,
                        ])).stdout
                        as String,
                  )['packets']
                  as List;
          final packet =
              packets[damage == 'video-end'
                      ? packets.length - 2
                      : packets.length ~/ 2]
                  as Map;
          final data = await file.readAsBytes();
          final start = int.parse(packet['pos'] as String),
              length = int.parse(packet['size'] as String);
          data.fillRange(start, start + length, 0);
          await file.writeAsBytes(data);
        }
        final repository = VerificationRepository(file.path);
        await DownloadMP4Worker(repository, executor: executor).run();
        expect(repository.commands.contains('commit'), damage == 'none');
        expect(repository.commands.contains('fail'), damage != 'none');
        expect(await file.exists(), isTrue);
      } finally {
        await dir.delete(recursive: true);
      }
    }, skip: available ? false : 'requires ffmpeg and ffprobe');
  }
}
