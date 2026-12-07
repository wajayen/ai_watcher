import 'app_failure.dart';
import 'resource_settings.dart';

mixin DeviceRepository {
  Future<Map<String, dynamic>> diagnostics() async =>
      throw AppFailure('目前環境不支援診斷匯出');
  Future<Map<String, dynamic>> lan(
    String command,
    Map<String, dynamic> payload,
  ) async => throw AppFailure('目前環境不支援裝置互聯');
  Future<ResourceSettings> resourceSettings() async => const ResourceSettings();
  Future<ResourceSettings> saveResourceSettings(
    ResourceSettings settings,
  ) async => throw AppFailure('目前環境不支援資源設定');
}
