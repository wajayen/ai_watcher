import 'dart:convert';
import 'dart:io';

import 'package:media_kit/media_kit.dart';
import 'package:flutter/foundation.dart' show debugPrintSynchronously;

import 'app_build.dart';
import 'core_bridge.dart';
import 'media_pipeline.dart';
import 'native_core_transport.dart';
import 'native_protocol.dart';

Future<void> runAndroidPackageSmoke(List<String> arguments) async {
  if (arguments.length != 3) exit(2);
  final token = arguments[1];
  final port = int.tryParse(arguments[2]);
  if (!RegExp(r'^[0-9a-f]{16}$').hasMatch(token) ||
      port == null ||
      port < 1024 ||
      port > 65535) {
    exit(2);
  }
  final workspace = await Directory.systemTemp.createTemp('watcher-smoke-');
  Player? player;
  Map<String, Object> report;
  try {
    final build = await NativeCoreTransport().request({
      'action': NativeAction.initialize,
      'directory': workspace.path,
    });
    if (build['standalone'] != true ||
        build['allSources'] != allSourcesEnabled) {
      throw StateError('Android 原生核心初始化失敗');
    }
    player = Player(
      configuration: const PlayerConfiguration(muted: true, vo: 'null'),
    );
    await player.setAudioTrack(AudioTrack.no());
    final base = 'http://127.0.0.1:$port';
    await _checkSmokeStart(player, '$base/fixture.mp4');
    await player.pause();
    final seek = player.stream.position.firstWhere(
      (time) => time.inMilliseconds >= 1900,
    );
    await player.seek(const Duration(milliseconds: 2200));
    await seek.timeout(const Duration(seconds: 10));
    await player.stop();
    await _checkSmokeStart(player, '$base/index.m3u8');
    report = {
      'ok': true,
      'version': const String.fromEnvironment('APP_VERSION'),
      'nativeCore': true,
      'allSources': build['allSources'] == true,
      'playback': ['mp4', 'mp4-seek', 'hls', 'switch-media'],
    };
  } catch (error) {
    report = {'ok': false, 'error': error.toString()};
  } finally {
    await player?.dispose();
    await workspace.delete(recursive: true);
  }
  debugPrintSynchronously('WATCHER_APK_SMOKE $token ${jsonEncode(report)}');
  exit(report['ok'] == true ? 0 : 1);
}

Future<void> _checkSmokeStart(Player player, String url) async {
  final advancing = player.stream.position.firstWhere(
    (time) => time.inMilliseconds >= 400,
  );
  await player.open(Media(url));
  await advancing.timeout(const Duration(seconds: 20));
  if ((player.state.width ?? 0) <= 0 || (player.state.height ?? 0) <= 0) {
    throw StateError('播放器未解碼出影片畫面');
  }
}

Future<void> runPackageSmoke(List<String> arguments) async {
  final stream = arguments.first == '--package-stream-smoke';
  if (stream ? arguments.length != 4 : arguments.length != 3) exit(2);
  final report = File(arguments[1]), input = arguments[2];
  Player? player;
  final timings = <String, int>{};
  final clock = Stopwatch()..start();
  try {
    final repository = NativeRepository();
    await repository.initialize();
    timings['nativeInitializeMs'] = clock.elapsedMilliseconds;
    clock.reset();
    var playbackInput = input;
    if (stream) {
      final address = Uri.parse(input);
      if (address.scheme != 'http' ||
          address.host != '127.0.0.1' ||
          !const {'hls', 'mp4'}.contains(arguments[3])) {
        throw const FormatException('播放驗證僅接受本機合成串流');
      }
    } else {
      final executor = FFmpegExecutor();
      final probe = await executor.probe(input);
      verifyMediaDuration(probe, 3);
      final remuxed = File(
        '${report.parent.path}${Platform.pathSeparator}remuxed.mkv',
      );
      await executor.run([
        '-i',
        input,
        '-map',
        '0:v:0',
        '-c',
        'copy',
        remuxed.path,
      ]);
      verifyMediaDuration(await executor.probe(remuxed.path), 3);
      playbackInput = remuxed.path;
    }
    timings['mediaPreparationMs'] = clock.elapsedMilliseconds;
    clock.reset();
    player = Player(
      configuration: const PlayerConfiguration(muted: true, vo: 'null'),
    );
    await player.setVideoTrack(VideoTrack.auto());
    await player.setAudioTrack(AudioTrack.no());
    final advancing = player.stream.position.firstWhere(
      (time) => time.inMilliseconds >= 400,
    );
    clock.reset();
    await player.open(Media(playbackInput));
    await advancing.timeout(const Duration(seconds: 20));
    timings['firstPosition400Ms'] = clock.elapsedMilliseconds;
    if (!stream || arguments[3] == 'mp4') {
      clock.reset();
      await player.pause();
      final seek = player.stream.position.firstWhere(
        (time) => time.inMilliseconds >= 1400,
      );
      await player.seek(const Duration(milliseconds: 1600));
      await seek.timeout(const Duration(seconds: 10));
      timings['seek1600Ms'] = clock.elapsedMilliseconds;
    }
    await report.writeAsString(
      jsonEncode({
        'ok': true,
        'nativeCore': true,
        if (!stream) ...{'ffprobe': true, 'remux': true},
        if (stream) 'stream': arguments[3],
        'mediaKitPlayback': true,
        'timingsMs': timings,
        'memoryBytes': {
          'rss': ProcessInfo.currentRss,
          'peakRss': ProcessInfo.maxRss,
        },
      }),
      flush: true,
    );
    await player.dispose();
    exit(0);
  } catch (error) {
    await player?.dispose();
    await report.writeAsString(
      jsonEncode({'ok': false, 'error': error.toString()}),
      flush: true,
    );
    exit(1);
  }
}
