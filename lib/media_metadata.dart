import 'dart:collection';
import 'dart:convert';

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
