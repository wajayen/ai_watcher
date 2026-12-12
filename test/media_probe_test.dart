import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:watcher/media_pipeline.dart';
import 'package:watcher/download_media_policy.dart';
import 'package:watcher/app_failure.dart';

import 'media_library_test.dart' show ProcessMediaExecutor;

void main() {
  final probe = MediaProbe({
    'streams': [],
    'format': {'duration': '1'},
  });
  Matcher failure(String code) =>
      throwsA(isA<AppFailure>().having((e) => e.code, 'code', code));

  test('timed out probe fences file cleanup until native completion', () async {
    final result = Completer<MediaProbe>();
    final executor = FFmpegExecutor(
      probeStarter: (_) async => MediaProbeTask(88, result.future),
      cancelSession: (_) async {},
      probeTimeout: const Duration(milliseconds: 20),
    );
    await expectLater(
      executor.probe('synthetic.mp4'),
      failure('media_probe_timeout'),
    );
    var cleaned = false;
    final drain = waitForMediaTasks(executor).then((_) => cleaned = true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(cleaned, isFalse);
    await expectLater(executor.run([]), failure('media_execution_busy'));
    result.complete(probe);
    await drain;
    expect(cleaned, isTrue);
  });

  test('probe and mux share local HLS and decryption input options', () {
    const key = '00112233445566778899aabbccddeeff';
    final args = mediaInputArguments('synthetic.m3u8', decryptionKey: key);
    expect(args.indexOf('-decryption_key'), lessThan(args.indexOf('-i')));
    expect(
      args,
      containsAll(['-allowed_extensions', 'ALL', '-extension_picky', '0']),
    );
    expect(args[args.indexOf('-protocol_whitelist') + 1], 'file,crypto,data');
    expect(
      mediaInputArguments('synthetic.mp4'),
      isNot(contains('-allowed_extensions')),
    );
    expect(
      () => mediaInputArguments('synthetic.mp4', decryptionKey: 'invalid'),
      throwsA(isA<AppFailure>()),
    );
  });

  test(
    'cancel before a probe handle arrives closes the late native session',
    () async {
      final starting = Completer<MediaProbeTask>();
      final canceled = <int>[];
      final executor = FFmpegExecutor(
        probeStarter: (_) => starting.future,
        cancelSession: (id) async {
          canceled.add(id);
        },
      );
      final result = executor.probe('synthetic.mp4');
      final check = expectLater(result, failure('cancelled'));
      await executor.cancel();
      starting.complete(MediaProbeTask(41, Completer<MediaProbe>().future));
      await check;
      expect(canceled, contains(41));
    },
  );

  test(
    'cancel targets a running probe and rejects a late successful result',
    () async {
      final completed = Completer<MediaProbe>();
      final canceled = <int>[];
      final executor = FFmpegExecutor(
        probeStarter: (_) async => MediaProbeTask(42, completed.future),
        cancelSession: (id) async {
          canceled.add(id);
          if (!completed.isCompleted) completed.complete(probe);
        },
      );
      final result = executor.probe('synthetic.mp4');
      final check = expectLater(result, failure('cancelled'));
      await Future<void>.delayed(Duration.zero);
      await executor.cancel();
      await check;
      expect(canceled, contains(42));
    },
  );

  test(
    'a probe timeout cancels its session and preserves a typed failure',
    () async {
      final canceled = <int>[];
      final executor = FFmpegExecutor(
        probeTimeout: const Duration(milliseconds: 20),
        probeStarter: (_) async =>
            MediaProbeTask(43, Completer<MediaProbe>().future),
        cancelSession: (id) async {
          canceled.add(id);
        },
      );
      await expectLater(
        executor.probe('synthetic.mp4'),
        failure('media_probe_timeout'),
      );
      expect(canceled, contains(43));
    },
  );

  test('a handle returned after startup timeout is still canceled', () async {
    final starting = Completer<MediaProbeTask>();
    final closed = Completer<void>();
    final executor = FFmpegExecutor(
      probeTimeout: const Duration(milliseconds: 20),
      probeStarter: (_) => starting.future,
      cancelSession: (id) async {
        expect(id, 44);
        if (!closed.isCompleted) closed.complete();
      },
    );
    await expectLater(
      executor.probe('synthetic.mp4'),
      failure('media_probe_timeout'),
    );
    starting.complete(MediaProbeTask(44, Future.value(probe)));
    await closed.future.timeout(const Duration(seconds: 1));
  });

  test(
    'CENC input is probed with its key and remuxed to directly decodable MP4',
    () async {
      try {
        await Process.run('ffmpeg', ['-version']);
      } on ProcessException {
        markTestSkipped('FFmpeg is required for synthetic CENC verification');
        return;
      }
      final directory = await Directory.systemTemp.createTemp('watcher-cenc-');
      try {
        const key = '00112233445566778899aabbccddeeff';
        final input = '${directory.path}/encrypted.mp4',
            output = '${directory.path}/playable.mp4';
        final encoded = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-y',
          '-f',
          'lavfi',
          '-i',
          'testsrc2=size=128x72:rate=5',
          '-t',
          '1',
          '-c:v',
          'libx264',
          '-threads',
          '1',
          '-pix_fmt',
          'yuv420p',
          '-encryption_scheme',
          'cenc-aes-ctr',
          '-encryption_key',
          key,
          '-encryption_kid',
          '01020304050607080910111213141516',
          input,
        ]);
        expect(encoded.exitCode, 0, reason: encoded.stderr.toString());
        final executor = ProcessMediaExecutor();
        final source = await executor.probe(input, decryptionKey: key);
        expect(source.videoCodec, 'h264');
        expect(source.video['width'], 128);
        final policy = DownloadMediaPolicy(source);
        await executor.run(policy.arguments(input, output, key));
        policy.verify(await executor.probe(output));
        final decoded = await Process.run('ffmpeg', [
          '-v',
          'error',
          '-i',
          output,
          '-f',
          'null',
          '-',
        ]);
        expect(decoded.exitCode, 0, reason: decoded.stderr.toString());
      } finally {
        await directory.delete(recursive: true);
      }
    },
  );
}
