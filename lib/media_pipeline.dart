import 'dart:async';
import 'dart:math';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/ffprobe_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';

import 'core_bridge.dart';
import 'models.dart';
import 'app_diagnostics.dart';
import 'media_execution.dart';
import 'media_metadata.dart';
export 'media_execution.dart';

class MediaProbe {
  MediaProbe(this.raw);
  final Map<String, dynamic> raw;
  List<Map<String, dynamic>> get streams => (raw['streams'] as List? ?? [])
      .whereType<Map>()
      .map((s) => Map<String, dynamic>.from(s))
      .toList();
  Map<String, dynamic> get video => streams.firstWhere(
    (s) =>
        s['codec_type'] == 'video' &&
        (s['disposition'] as Map?)?['attached_pic'] != 1,
    orElse: () => {},
  );
  Map<String, dynamic> get audio =>
      streams.firstWhere((s) => s['codec_type'] == 'audio', orElse: () => {});
  List<Map<String, dynamic>> get audioTracks =>
      streams.where((s) => s['codec_type'] == 'audio').toList();
  List<Map<String, dynamic>> get subtitles =>
      streams.where((s) => s['codec_type'] == 'subtitle').toList();
  List<Map<String, dynamic>> get attachments =>
      streams.where((s) => s['codec_type'] == 'attachment').toList();
  String get hdrSignature => mediaMetadataSignature(hdrSideData(video));
  String get attachmentSignature => mediaMetadataSignature([
    for (final stream in attachments)
      {
        'codec': stream['codec_name'],
        'hash': stream['extradata_hash'],
        'filename': (stream['tags'] as Map?)?['filename'],
        'mimetype': (stream['tags'] as Map?)?['mimetype'],
      },
  ]);
  String get trackSignature => [...audioTracks, ...subtitles]
      .map(
        (s) => [
          s['codec_type'],
          s['codec_name'],
          s['sample_rate'],
          s['channels'],
          s['channel_layout'],
          (s['tags'] as Map?)?['language'],
          (s['tags'] as Map?)?['title'],
        ].join('|'),
      )
      .join(';');
  int get bitDepth => mediaBitDepth(video);
  bool get protectedVideo =>
      hdrSideData(video).isNotEmpty ||
      bitDepth > 8 ||
      video['color_primaries'] == 'bt2020' ||
      '${video['color_space']}'.startsWith('bt2020') ||
      {'smpte2084', 'arib-std-b67'}.contains(video['color_transfer']) ||
      '${video['side_data_list']}'.toLowerCase().contains('dovi');
  double get duration =>
      double.tryParse('${(raw['format'] as Map?)?['duration']}') ?? 0;
  String get videoCodec => video['codec_name'] as String? ?? '';
  bool get hasAudio => audio.isNotEmpty;
  String get videoSignature => [
    video['codec_name'],
    video['width'],
    video['height'],
    video['pix_fmt'],
    video['sample_aspect_ratio'] ?? '1:1',
    video['color_transfer'] ?? 'unknown',
    video['color_primaries'] ?? 'unknown',
    video['color_space'] ?? 'unknown',
    video['color_range'] ?? 'unknown',
    video['chroma_location'] ?? 'unknown',
    hdrSignature,
  ].join('|');
  String get audioSignature => !hasAudio
      ? 'none'
      : [
          audio['codec_name'],
          audio['profile'] ?? 'unknown',
          audio['sample_rate'],
          audio['channels'],
          audio['channel_layout'],
          audio['extradata_hash'] ?? 'unknown',
        ].join('|');
}

void verifyPreservedMediaMetadata(MediaProbe source, MediaProbe output) {
  if (source.protectedVideo && source.videoSignature != output.videoSignature) {
    throw AppFailure('HDR 色彩或中繼資料無法完整保留，原始檔案已保留。');
  }
  if (source.attachmentSignature != output.attachmentSignature ||
      source.attachments.any(
        (stream) =>
            stream['extradata_hash'] is! String ||
            (stream['extradata_hash'] as String).isEmpty,
      )) {
    throw AppFailure('字幕字型附件無法完整保留，原始檔案已保留。');
  }
}

class MergePlan {
  MergePlan._(
    this.video,
    this.audio,
    this.videoChanges,
    this.audioChanges,
    this.transportStream,
    this.canonicalAac,
  );
  final MediaProbe video;
  final MediaProbe? audio;
  final List<bool> videoChanges;
  final List<bool> audioChanges;
  final bool transportStream;
  final bool canonicalAac;
  int get videoTranscodes => videoChanges.where((change) => change).length;
  int get audioTranscodes => audioChanges.where((change) => change).length;

  static MediaProbe _majority(
    List<MediaProbe> probes,
    String Function(MediaProbe) signature,
  ) {
    final groups = <String, List<MediaProbe>>{};
    for (final probe in probes) {
      groups.putIfAbsent(signature(probe), () => []).add(probe);
    }
    final ordered = groups.values.toList()
      ..sort((a, b) {
        final count = b.length.compareTo(a.length);
        return count != 0
            ? count
            : b
                  .fold<double>(0, (s, p) => s + p.duration)
                  .compareTo(a.fold<double>(0, (s, p) => s + p.duration));
      });
    return ordered.first.first;
  }

  factory MergePlan.create(List<MediaProbe> probes) {
    if (probes.length < 2 ||
        probes.any((p) => p.videoCodec.isEmpty || p.duration <= 0)) {
      throw AppFailure('請至少選擇兩集完整影片');
    }
    final attachmentReference = probes.first.attachmentSignature;
    if (probes.any((p) => p.attachmentSignature != attachmentReference) ||
        probes
            .expand((p) => p.attachments)
            .any(
              (s) =>
                  s['extradata_hash'] is! String ||
                  (s['extradata_hash'] as String).isEmpty,
            )) {
      throw AppFailure('分集的字幕字型附件不一致或缺少完整性資訊，原始檔案已保留。');
    }
    final video = _majority(probes, (p) => p.videoSignature);
    final withAudio = probes.where((p) => p.hasAudio).toList();
    final audio = withAudio.isEmpty
        ? null
        : _majority(withAudio, (p) => p.audioSignature);
    final multipleTracks = probes.any(
      (p) => p.audioTracks.length > 1 || p.subtitles.isNotEmpty,
    );
    if (multipleTracks &&
        probes.any((p) => p.trackSignature != probes.first.trackSignature)) {
      throw AppFailure('分集的音軌或字幕數量、語言、格式不同，請先依分集匯出；原始檔案已保留。');
    }
    final vc = probes
        .map((p) => p.videoSignature != video.videoSignature)
        .toList();
    var ac = probes
        .map((p) => audio != null && p.audioSignature != audio.audioSignature)
        .toList();
    final canonicalAac =
        audio?.audio['codec_name'] == 'aac' && ac.any((change) => change);
    if (canonicalAac) ac = List.filled(probes.length, true);
    if (vc.any((v) => v) && !{'h264', 'hevc'}.contains(video.videoCodec)) {
      throw AppFailure('多數分集使用 ${video.videoCodec}，目前無法將其他格式轉換為此編碼；原始檔案已保留。');
    }
    for (var i = 0; i < probes.length; i++) {
      if (!vc[i]) continue;
      if (probes[i].protectedVideo || video.protectedVideo) {
        throw AppFailure('HDR 或高位元深度影片無法安全統一編碼，原始檔案已保留。');
      }
      final source = probes[i].video['color_transfer'];
      final target = video.video['color_transfer'];
      if ((source == 'smpte2084' ||
              source == 'arib-std-b67' ||
              target == 'smpte2084' ||
              target == 'arib-std-b67') &&
          source != target) {
        throw AppFailure('分集包含不同 HDR 色彩格式，暫不自動轉換，以免改變畫面色彩。');
      }
    }
    if (audio != null &&
        ac.any((a) => a) &&
        !{
          'aac',
          'ac3',
          'eac3',
          'flac',
          'alac',
          'mp2',
          'pcm_s16le',
          'pcm_s24le',
        }.contains(audio.audio['codec_name'])) {
      throw AppFailure('多數音軌格式暫不支援統一編碼，可先依分集匯出。');
    }
    final transport =
        !multipleTracks &&
        probes.every((p) => p.attachments.isEmpty) &&
        {'h264', 'hevc'}.contains(video.videoCodec) &&
        (audio == null ||
            {'aac', 'ac3', 'eac3', 'mp2'}.contains(audio.audio['codec_name']));
    if (!transport &&
        probes.any(
          (p) => p.video['extradata_hash'] != video.video['extradata_hash'],
        )) {
      throw AppFailure('影片編碼參數不適合直接串接，可保留分集並匯出至 Emby。');
    }
    return MergePlan._(video, audio, vc, ac, transport, canonicalAac);
  }

  List<String> normalizeArguments(
    String input,
    String output,
    MediaProbe probe,
    int index,
  ) {
    final args = <String>['-i', input];
    final addSilence = audio != null && !probe.hasAudio;
    if (addSilence) {
      final layout = intValue(audio!.audio['channels']) == 1
          ? 'mono'
          : intValue(audio!.audio['channels']) == 2
          ? 'stereo'
          : audio!.audio['channel_layout'] as String? ?? 'stereo';
      args.addAll([
        '-f',
        'lavfi',
        '-i',
        'anullsrc=r=${audio!.audio['sample_rate']}:cl=$layout',
      ]);
    }
    args.addAll(['-map', '0:V:0']);
    if (audio != null) args.addAll(['-map', addSilence ? '1:a:0' : '0:a']);
    args.addAll([
      '-map',
      '0:s?',
      '-c:s',
      'copy',
      '-map',
      '0:t?',
      '-c:t',
      'copy',
    ]);
    if (videoChanges[index]) {
      final width = intValue(video.video['width']),
          height = intValue(video.video['height']);
      final pixel = video.video['pix_fmt'] as String? ?? 'yuv420p';
      final aspect = (video.video['sample_aspect_ratio'] as String? ?? '1:1')
          .replaceAll(':', '/');
      args.addAll([
        '-c:v',
        video.videoCodec == 'hevc' ? 'libx265' : 'libx264',
        '-preset',
        'veryfast',
        '-crf',
        '18',
        '-threads',
        '2',
        '-vf',
        'scale=$width:$height:force_original_aspect_ratio=decrease,pad=$width:$height:(ow-iw)/2:(oh-ih)/2,setsar=$aspect,format=$pixel',
      ]);
      if (video.videoCodec == 'hevc') {
        args.addAll(['-x265-params', 'pools=2:frame-threads=1']);
      }
    } else {
      args.addAll(['-c:v', 'copy']);
    }
    if (audio != null) {
      if (audioChanges[index]) {
        args.addAll([
          '-c:a',
          audio!.audio['codec_name'] as String,
          '-ar',
          '${audio!.audio['sample_rate']}',
          '-ac',
          '${audio!.audio['channels']}',
        ]);
        if (canonicalAac) args.addAll(['-profile:a', 'aac_low']);
        if ({
          'aac',
          'ac3',
          'eac3',
          'mp2',
        }.contains(audio!.audio['codec_name'])) {
          args.addAll(['-b:a', '192k']);
        }
      } else {
        args.addAll(['-c:a', 'copy']);
      }
    }
    if (addSilence) args.addAll(['-t', probe.duration.toStringAsFixed(6)]);
    args.addAll(['-map_metadata', '0', '-avoid_negative_ts', 'make_zero']);
    if (transportStream) {
      args.addAll([
        '-bsf:v',
        video.videoCodec == 'h264' ? 'h264_mp4toannexb' : 'hevc_mp4toannexb',
        '-mpegts_flags',
        '+resend_headers',
        '-f',
        'mpegts',
      ]);
    }
    return [...args, output];
  }
}

List<String> mediaDecodeArguments(String file) => [
  '-xerror',
  '-err_detect',
  'explode',
  ...mediaInputArguments(file),
  '-map',
  '0:V:0',
  '-map',
  '0:a?',
  '-sn',
  '-dn',
  '-f',
  'null',
  '-',
];

List<String> mediaInputArguments(String file, {String decryptionKey = ''}) {
  if (file.isEmpty || file.contains('\u0000')) {
    throw AppFailure('無效的本機媒體路徑', code: 'media_input');
  }
  if (decryptionKey.isNotEmpty &&
      !RegExp(r'^[a-fA-F0-9]{32}$').hasMatch(decryptionKey)) {
    throw AppFailure('媒體解密金鑰格式無效', code: 'media_key');
  }
  return [
    '-protocol_whitelist',
    'file,crypto,data',
    if (decryptionKey.isNotEmpty) ...['-decryption_key', decryptionKey],
    if (file.toLowerCase().endsWith('.m3u8')) ...[
      '-allowed_extensions',
      'ALL',
      '-extension_picky',
      '0',
    ],
    '-i',
    file,
  ];
}

abstract class MediaExecutor {
  Future<MediaProbe> probe(String file, {String decryptionKey = ''});
  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  });
  Future<void> cancel();
}

class MediaProbeTask {
  MediaProbeTask(this.id, this.result);
  final int id;
  final Future<MediaProbe> result;
}

typedef MediaProbeStarter =
    Future<MediaProbeTask> Function(List<String> arguments);

class FFmpegExecutor implements MediaExecutor {
  FFmpegExecutor({
    MediaProbeStarter? probeStarter,
    MediaExecutionStarter? executionStarter,
    MediaExecutionLimits executionLimits = const MediaExecutionLimits(),
    Future<void> Function(int)? cancelSession,
    this.probeTimeout = const Duration(seconds: 45),
  }) : _startProbe = probeStarter ?? _nativeProbe,
       _cancelSession = cancelSession ?? FFmpegKit.cancel,
       _execution = MediaExecutionSupervisor(
         start: executionStarter ?? _nativeExecution,
         stop: cancelSession ?? FFmpegKit.cancel,
         limits: executionLimits,
       );
  final MediaProbeStarter _startProbe;
  final Future<void> Function(int) _cancelSession;
  final Duration probeTimeout;
  int? _probeSession;
  final MediaExecutionSupervisor _execution;
  final _probeWork = <Future<void>>{};
  Future<void> get settled async {
    await Future.wait([_execution.settled, ..._probeWork]);
  }

  bool get pendingExecution => _execution.busy || _probeWork.isNotEmpty;
  int _cancelGeneration = 0;

  static Future<MediaProbeTask> _nativeProbe(List<String> arguments) async {
    final finished = Completer<MediaProbe>();
    finished.future.ignore();
    final session =
        await FFprobeKit.getMediaInformationFromCommandArgumentsAsync(
          arguments,
          (result) async {
            try {
              final code = await result.getReturnCode();
              if (ReturnCode.isCancel(code)) {
                throw AppFailure('媒體探測已取消', code: 'cancelled');
              }
              final data = result.getMediaInformation()?.getAllProperties();
              if (!ReturnCode.isSuccess(code) || data == null) {
                throw AppFailure('無法讀取本機影片資訊，原始檔案已保留。', code: 'media_probe');
              }
              if (!finished.isCompleted) {
                finished.complete(MediaProbe(Map<String, dynamic>.from(data)));
              }
            } catch (error, stack) {
              if (!finished.isCompleted) finished.completeError(error, stack);
            }
          },
        );
    final id = session.getSessionId();
    if (id == null) throw AppFailure('無法建立媒體探測工作', code: 'media_probe');
    return MediaProbeTask(id, finished.future);
  }

  @override
  Future<MediaProbe> probe(String file, {String decryptionKey = ''}) async =>
      _probeInputs(mediaInputArguments(file, decryptionKey: decryptionKey));

  Future<MediaProbe> probePlayback(PlaybackPlan plan) async {
    if (plan.local) return probe(plan.url, decryptionKey: plan.decryptionKey);
    final uri = Uri.tryParse(plan.url);
    if (uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw AppFailure('投放媒體位址無效', code: 'media_input');
    }
    final inputs = mediaInputArguments(
      plan.url,
      decryptionKey: plan.decryptionKey,
    );
    inputs[inputs.indexOf('file,crypto,data')] =
        'file,http,https,tcp,tls,crypto,data';
    return _probeInputs([
      '-rw_timeout',
      '20000000',
      if (plan.headers.isNotEmpty) ...[
        '-headers',
        '${plan.headers.entries.map((entry) => '${entry.key}: ${entry.value}').join('\r\n')}\r\n',
      ],
      ...inputs,
    ]);
  }

  Future<MediaProbe> _probeInputs(List<String> inputs) async {
    if (pendingExecution) {
      throw AppFailure('上一個媒體工作尚未停止，檔案已保留', code: 'media_execution_busy');
    }
    final arguments = [
      '-v',
      'error',
      '-hide_banner',
      '-print_format',
      'json',
      '-show_format',
      '-show_streams',
      '-show_data_hash',
      'sha256',
      ...inputs,
    ];
    final generation = _cancelGeneration;
    final clock = Stopwatch()..start();
    var abandoned = false;
    MediaProbeTask? task;
    Future<void>? stopping;
    Future<void> stop(int id) =>
        stopping ??= _cancelSession(id).timeout(const Duration(seconds: 5));
    final starting = _startProbe(arguments);
    late final Future<void> drain;
    drain = starting
        .then((task) => task.result)
        .then<void>((_) {}, onError: (Object _, StackTrace _) {})
        .whenComplete(() {
          _probeWork.remove(drain);
        });
    _probeWork.add(drain);
    starting.then<void>((late) {
      late.result.ignore();
      if (abandoned || generation != _cancelGeneration) {
        stop(late.id).catchError((Object error) {
          AppDiagnostics.record(
            'media_probe_late_cleanup_failed',
            message: error,
          );
        }).ignore();
      }
    }).ignore();
    try {
      task = await starting.timeout(probeTimeout);
      _probeSession = task.id;
      if (generation != _cancelGeneration) {
        await stop(task.id);
        throw AppFailure('媒體探測已取消', code: 'cancelled');
      }
      final remaining = probeTimeout - clock.elapsed;
      if (remaining <= Duration.zero) throw TimeoutException('media probe');
      final probe = await task.result.timeout(remaining);
      if (generation != _cancelGeneration) {
        throw AppFailure('媒體探測已取消', code: 'cancelled');
      }
      await drain;
      return probe;
    } on TimeoutException {
      abandoned = true;
      if (task != null) {
        try {
          await stop(task.id);
        } catch (error) {
          AppDiagnostics.record('media_probe_cancel_failed', message: error);
        }
      }
      throw AppFailure('媒體探測逾時，原始檔案已保留，請稍後重試。', code: 'media_probe_timeout');
    } finally {
      abandoned = true;
      if (task != null && _probeSession == task.id) _probeSession = null;
    }
  }

  static Future<MediaExecutionTask> _nativeExecution(
    List<String> arguments,
    void Function(Duration) progress,
  ) async {
    final finished = Completer<void>();
    finished.future.ignore();
    final session = await FFmpegKit.executeWithArgumentsAsync(
      [
        '-hide_banner',
        '-loglevel',
        'error',
        '-nostdin',
        '-y',
        '-protocol_whitelist',
        'file,crypto,data',
        ...arguments,
      ],
      (result) async {
        try {
          final code = await result.getReturnCode();
          if (finished.isCompleted) return;
          if (ReturnCode.isSuccess(code)) {
            finished.complete();
          } else {
            finished.completeError(
              AppFailure(
                ReturnCode.isCancel(code)
                    ? '已取消本機媒體處理'
                    : '本機媒體處理失敗（${code?.getValue() ?? -1}），原始檔案已保留',
                code: ReturnCode.isCancel(code)
                    ? 'cancelled'
                    : 'media_execution',
              ),
            );
          }
        } catch (error, stack) {
          if (!finished.isCompleted) finished.completeError(error, stack);
        }
      },
      null,
      (statistics) => progress(Duration(milliseconds: statistics.getTime())),
    );
    final id = session.getSessionId();
    if (id == null) throw AppFailure('無法建立媒體工作', code: 'media_execution');
    return MediaExecutionTask(id, finished.future);
  }

  @override
  Future<void> run(
    List<String> arguments, {
    double duration = 0,
    void Function(double)? progress,
  }) {
    if (_probeWork.isNotEmpty) {
      return Future.error(
        AppFailure('媒體探測尚未停止，檔案已保留', code: 'media_execution_busy'),
      );
    }
    return _execution.run(arguments, duration: duration, progress: progress);
  }

  @override
  Future<void> cancel() async {
    _cancelGeneration++;
    final sessions = {_probeSession}.whereType<int>();
    await _execution.cancel();
    await Future.wait(
      sessions.map(
        (id) => _cancelSession(id).timeout(const Duration(seconds: 5)),
      ),
    );
  }
}

void verifyMediaDuration(MediaProbe probe, double expected) {
  if (probe.videoCodec.isEmpty ||
      !probe.duration.isFinite ||
      probe.duration <= 0 ||
      expected > 0 &&
          (probe.duration - expected).abs() > max(2, expected * .02)) {
    throw AppFailure('產生的影片長度或視訊軌不完整，原分集已保留。');
  }
}

String concatFileLine(String file) {
  if (file.contains('\n') || file.contains('\r')) {
    throw AppFailure('檔案路徑不可包含換行字元');
  }
  return "file '${file.replaceAll("'", "'\\''")}'";
}

Future<void> waitForMediaTasks(MediaExecutor executor) async {
  if (executor is FFmpegExecutor) await executor.settled;
}
