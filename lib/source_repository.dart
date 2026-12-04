import 'app_failure.dart';
import 'models.dart';
import 'source_status.dart';

mixin SourceRepository {
  bool get supportsSourceManagement => false;
  Future<SourceStatus> sourceStatus(String source) async =>
      SourceStatus.fromJson({'source': source});
  Future<SourceStatus> startSourceJob(
    String source,
    String operation, {
    Drama? drama,
  }) async => throw AppFailure('目前環境不支援站源管理');
  Future<SourceStatus> cancelSourceJob(String source) async =>
      throw AppFailure('目前環境不支援站源管理');
}
