import 'app_repository.dart';
import 'models.dart';

class DownloadSnapshotCache {
  DownloadSnapshotCache._(this.repository);
  static final _instances = Expando<DownloadSnapshotCache>();
  static DownloadSnapshotCache forRepository(AppRepository repository) =>
      _instances[repository] ??= DownloadSnapshotCache._(repository);
  final AppRepository repository;
  Object? _scope;
  List<DownloadJob>? _jobs;
  DateTime _updated = DateTime(2000);
  Future<List<DownloadJob>>? _pending;

  Future<List<DownloadJob>> read(Object scope, {bool force = false}) {
    if (_scope != scope) {
      _scope = scope;
      _jobs = null;
      _pending = null;
    }
    if (_pending != null) return _pending!;
    if (!force &&
        _jobs != null &&
        DateTime.now().difference(_updated) < const Duration(seconds: 1)) {
      return Future.value(_jobs!);
    }
    late final Future<List<DownloadJob>> request;
    request = repository
        .downloads()
        .then((jobs) {
          final snapshot = List<DownloadJob>.unmodifiable(jobs);
          if (_scope == scope) {
            _jobs = snapshot;
            _updated = DateTime.now();
          }
          return snapshot;
        })
        .whenComplete(() {
          if (identical(_pending, request)) _pending = null;
        });
    return _pending = request;
  }
}
