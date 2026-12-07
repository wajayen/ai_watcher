import 'models.dart';

class PlaybackSessionController {
  Future<void> _operations = Future<void>.value();
  int _generation = 0;
  PlaybackPlan? _plan;

  PlaybackPlan? get plan => _plan;

  void install(PlaybackPlan plan) => _plan = plan;

  PlaybackPlan? detach() {
    final plan = _plan;
    _plan = null;
    return plan;
  }

  Future<void> releaseCurrent(Future<void> Function(String) release) async {
    final plan = detach();
    if (plan != null) await release(plan.session);
  }

  int get generation => _generation;
  Future<void> get pendingOperations => _operations;

  int begin() => ++_generation;

  void invalidate() {
    _generation++;
  }

  bool isCurrent(int generation) => generation == _generation;

  Future<void> serialize(Future<void> Function() operation) {
    final next = _operations.catchError((Object _) {}).then((_) => operation());
    _operations = next;
    return next;
  }
}
