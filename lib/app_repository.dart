import 'catalog_repository.dart';
import 'device_repository.dart';
import 'download_repository.dart';
import 'playback_repository.dart';
import 'source_repository.dart';

export 'app_failure.dart';

abstract class AppRepository
    with
        CatalogRepository,
        DeviceRepository,
        DownloadRepository,
        PlaybackRepository,
        SourceRepository {
  Future<void> initialize();
}
