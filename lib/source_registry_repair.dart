import 'package:flutter/foundation.dart';

/// 記錄原生核心自動修復的站源，供啟動後提醬重新登入。
final class SourceRegistryRepair {
  static final ValueNotifier<List<String>> sources =
      ValueNotifier<List<String>>(const []);

  static void publish(List<String> values) =>
      sources.value = List<String>.unmodifiable(values);
}
