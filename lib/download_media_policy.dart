import 'app_failure.dart';
import 'media_pipeline.dart';

class DownloadMediaPolicy {
  DownloadMediaPolicy(this.source) {
    if (source.attachments.isNotEmpty) {
      throw AppFailure(
        '來源含 MP4 無法保留的字幕字型附件，請保留原始檔案或匯出 MKV',
        code: 'media_policy',
      );
    }
    final videos = source.streams
        .where((stream) => stream['codec_type'] == 'video')
        .toList();
    final playable = videos
        .where(
          (stream) => (stream['disposition'] as Map?)?['attached_pic'] != 1,
        )
        .toList();
    if (playable.isEmpty) {
      throw AppFailure('來源沒有可封裝的主視訊，原始檔案已保留', code: 'media_policy');
    }
    video = playable.first;
    videoIndex = videos.indexOf(video);
    audio = source.streams
        .where((stream) => stream['codec_type'] == 'audio')
        .toList();
    subtitles = source.streams
        .where((stream) => stream['codec_type'] == 'subtitle')
        .toList();
    copyVideo = {'h264', 'hevc', 'av1', 'vp9'}.contains(video['codec_name']);
    final sideData = '${video['side_data_list']}'.toLowerCase();
    if (sideData.contains('dovi') || sideData.contains('dolby vision')) {
      throw AppFailure(
        'Dolby Vision 需要專用封裝策略，已保留原始下載，未自動降級 HDR',
        code: 'media_policy',
      );
    }
    if (!copyVideo &&
        (_depth(video) > 8 ||
            {'smpte2084', 'arib-std-b67'}.contains(video['color_transfer']) ||
            video['color_primaries'] == 'bt2020')) {
      throw AppFailure(
        '來源 HDR 或高位元深度不能安全轉為相容 MP4，原始檔案已保留',
        code: 'media_policy',
      );
    }
    if (audio.any(
      (stream) => {'dts', 'truehd'}.contains(stream['codec_name']),
    )) {
      throw AppFailure(
        '來源含需專用保留策略的 DTS／TrueHD 音軌，未自動降級，原始檔案已保留',
        code: 'media_policy',
      );
    }
    if (subtitles.any(
      (stream) => !{
        'mov_text',
        'subrip',
        'ass',
        'ssa',
        'webvtt',
        'text',
      }.contains(stream['codec_name']),
    )) {
      throw AppFailure(
        '來源含 MP4 無法安全保留的字幕格式，未省略字幕，原始下載已保留',
        code: 'media_policy',
      );
    }
  }

  final MediaProbe source;
  late final Map<String, dynamic> video;
  late final int videoIndex;
  late final List<Map<String, dynamic>> audio, subtitles;
  late final bool copyVideo;
  static const _copyAudio = {'aac', 'mp3', 'alac', 'ac3', 'eac3'};
  String get phase => !copyVideo
      ? '視訊轉碼'
      : audio.any((stream) => !_copyAudio.contains(stream['codec_name']))
      ? '音訊轉碼'
      : subtitles.any((stream) => stream['codec_name'] != 'mov_text')
      ? '字幕封裝'
      : '封裝';

  static int _depth(Map<String, dynamic> stream) {
    final explicit = int.tryParse('${stream['bits_per_raw_sample']}') ?? 0;
    if (explicit > 0) return explicit;
    final pixel = '${stream['pix_fmt']}';
    final match = RegExp(r'(9|10|12|14|16|32)(?:le|be)?$').firstMatch(pixel);
    if (match != null) return int.parse(match[1]!);
    return pixel.contains('48') || pixel.contains('64') ? 16 : 8;
  }

  List<String> arguments(String input, String output, String key) {
    final options = <String>[
      ...mediaInputArguments(input, decryptionKey: key),
      '-map',
      '0:v:$videoIndex',
      '-map',
      '0:a?',
      '-map',
      '0:s?',
      '-c:v',
      copyVideo ? 'copy' : 'libx264',
      if (!copyVideo) ...[
        '-preset',
        'veryfast',
        '-crf',
        '20',
        '-pix_fmt',
        'yuv420p',
      ],
      '-map_metadata',
      '0',
      '-map_chapters',
      '0',
    ];
    for (var i = 0; i < audio.length; i++) {
      final stream = audio[i];
      final copy = _copyAudio.contains(stream['codec_name']);
      options.addAll(['-c:a:$i', copy ? 'copy' : 'aac']);
      if (!copy) {
        options.addAll([
          '-b:a:$i',
          (int.tryParse('${stream['channels']}') ?? 2) > 2 ? '384k' : '192k',
        ]);
      }
      _metadata(options, stream, 'a', i);
    }
    for (var i = 0; i < subtitles.length; i++) {
      options.addAll([
        '-c:s:$i',
        subtitles[i]['codec_name'] == 'mov_text' ? 'copy' : 'mov_text',
      ]);
      _metadata(options, subtitles[i], 's', i);
    }
    options.addAll([
      '-avoid_negative_ts',
      'make_zero',
      '-movflags',
      '+faststart',
      '-f',
      'mp4',
      output,
    ]);
    return options;
  }

  static void _metadata(
    List<String> arguments,
    Map<String, dynamic> stream,
    String kind,
    int index,
  ) {
    final tags = stream['tags'];
    if (tags is Map) {
      for (final key in ['language', 'title']) {
        if (tags[key] case final String value) {
          arguments.addAll(['-metadata:s:$kind:$index', '$key=$value']);
        }
      }
    }
    final disposition = stream['disposition'];
    if (disposition is Map) {
      final flags = [
        'default',
        'dub',
        'original',
        'comment',
        'lyrics',
        'karaoke',
        'forced',
        'hearing_impaired',
        'visual_impaired',
        'clean_effects',
        'captions',
        'descriptions',
      ].where((flag) => disposition[flag] == 1).join('+');
      arguments.addAll([
        '-disposition:$kind:$index',
        flags.isEmpty ? '0' : flags,
      ]);
    }
  }

  static String _language(Map<String, dynamic> stream) {
    final tags = stream['tags'];
    final value = tags is Map
        ? '${tags['language'] ?? 'und'}'.toLowerCase()
        : 'und';
    return const {
          'en': 'eng',
          'zh': 'zho',
          'chi': 'zho',
          'ja': 'jpn',
          'ko': 'kor',
          'de': 'deu',
          'ger': 'deu',
          'fr': 'fra',
          'fre': 'fra',
          'es': 'spa',
        }[value] ??
        value;
  }

  void verify(MediaProbe output) {
    final outAudio = output.streams
        .where((stream) => stream['codec_type'] == 'audio')
        .toList();
    final outSubtitles = output.streams
        .where((stream) => stream['codec_type'] == 'subtitle')
        .toList();
    if (outAudio.length != audio.length ||
        outSubtitles.length != subtitles.length) {
      throw AppFailure('MP4 音軌或字幕數量不一致，原始下載已保留', code: 'media_policy');
    }
    if (!copyVideo && output.videoCodec != 'h264') {
      throw AppFailure('MP4 相容視訊轉碼結果無法核對，原始下載已保留', code: 'media_policy');
    }
    if (copyVideo) {
      if (output.videoCodec != video['codec_name'] ||
          _depth(output.video) != _depth(video)) {
        throw AppFailure('MP4 視訊編碼或位元深度變更，原始下載已保留', code: 'media_policy');
      }
      for (final field in [
        'color_transfer',
        'color_primaries',
        'color_space',
        'color_range',
        'chroma_location',
      ]) {
        final expected = video[field];
        if (expected is String &&
            expected.isNotEmpty &&
            expected != 'unknown' &&
            expected != 'unspecified' &&
            output.video[field] != expected) {
          throw AppFailure('MP4 色彩資訊無法核對，原始下載已保留', code: 'media_policy');
        }
      }
    }
    if (copyVideo && source.hdrSignature != output.hdrSignature) {
      throw AppFailure('MP4 HDR 中繼資料無法核對，原始下載已保留', code: 'media_policy');
    }
    for (var i = 0; i < audio.length; i++) {
      final expectedCodec = _copyAudio.contains(audio[i]['codec_name'])
          ? audio[i]['codec_name']
          : 'aac';
      if (outAudio[i]['codec_name'] != expectedCodec) {
        throw AppFailure('MP4 音軌編碼無法核對，原始下載已保留', code: 'media_policy');
      }
      final channels = int.tryParse('${audio[i]['channels']}') ?? 0;
      if (channels > 0 && outAudio[i]['channels'] != channels ||
          _language(audio[i]) != 'und' &&
              _language(audio[i]) != _language(outAudio[i])) {
        throw AppFailure('MP4 音軌聲道或語言無法核對，原始下載已保留', code: 'media_policy');
      }
    }
    for (var i = 0; i < subtitles.length; i++) {
      if (outSubtitles[i]['codec_name'] != 'mov_text') {
        throw AppFailure('MP4 字幕封裝無法核對，原始下載已保留', code: 'media_policy');
      }
      if (_language(subtitles[i]) != 'und' &&
          _language(subtitles[i]) != _language(outSubtitles[i])) {
        throw AppFailure('MP4 字幕語言無法核對，原始下載已保留', code: 'media_policy');
      }
    }
  }
}
