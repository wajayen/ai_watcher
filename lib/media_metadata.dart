import 'dart:collection';
import 'dart:convert';

int mediaBitDepth(Map<String, dynamic> stream) {
  final explicit = int.tryParse('${stream['bits_per_raw_sample']}') ?? 0;
  final pixel = '${stream['pix_fmt']}';
  final match = RegExp(r'(9|10|12|14|16|32)(?:le|be)?$').firstMatch(pixel);
  final inferred = match != null
      ? int.parse(match[1]!)
      : pixel.contains('48') || pixel.contains('64')
      ? 16
      : 8;
  return explicit > inferred ? explicit : inferred;
}

Object? _canonicalMetadata(Object? value) {
  if (value is Map) {
    return SplayTreeMap<String, Object?>.from({
      for (final entry in value.entries)
        entry.key.toString(): _canonicalMetadata(entry.value),
    });
  }
  if (value is List) return value.map(_canonicalMetadata).toList();
  return value;
}

String mediaMetadataSignature(Object? value) =>
    jsonEncode(_canonicalMetadata(value));

List<Map<String, dynamic>> hdrSideData(Map<String, dynamic> stream) =>
    (stream['side_data_list'] as List? ?? [])
        .whereType<Map>()
        .where((item) {
          final type = '${item['side_data_type']}'.toLowerCase();
          return type.contains('mastering display') ||
              type.contains('content light') ||
              type.contains('dovi') ||
              type.contains('dolby vision') ||
              type.contains('hdr dynamic') ||
              type.contains('hdr10');
        })
        .map((item) => Map<String, dynamic>.from(item))
        .toList()
      ..sort(
        (a, b) =>
            mediaMetadataSignature(a).compareTo(mediaMetadataSignature(b)),
      );
