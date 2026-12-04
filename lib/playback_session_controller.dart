class PlaybackSessionController {
  Future<void> _operations = Future<void>.value();
  int _generation = 0;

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
