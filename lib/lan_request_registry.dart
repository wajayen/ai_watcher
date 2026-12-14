import 'dart:async';

class LanRequestRegistry {
  LanRequestRegistry(this.cancelRequest, {this.onFailure});
  final Future<void> Function(String) cancelRequest;
  final void Function(Object)? onFailure;
  final _owners = <String, Set<String>>{};
  final _active = <String>{}, _cancelled = <String>{};
  int get activeCount => _active.length;

  Future<T> track<T>(
    String id,
    Future<T> Function() operation, {
    String owner = '',
    Set<String>? group,
  }) async {
    if (!_active.add(id)) throw StateError('重複的區網請求識別碼');
    final scope = _owners.putIfAbsent(owner, () => <String>{});
    scope.add(id);
    group?.add(id);
    try {
      return await operation();
    } finally {
      _active.remove(id);
      _cancelled.remove(id);
      scope.remove(id);
      if (scope.isEmpty) _owners.remove(owner);
      group?.remove(id);
    }
  }

  Future<void> cancel({String? owner, Set<String>? group}) async {
    final targets =
        (group ?? (owner == null ? _active : _owners[owner]) ?? <String>{})
            .toList();
    await Future.wait(
      targets.map((id) async {
        if (!_active.contains(id) || !_cancelled.add(id)) return;
        try {
          await cancelRequest(id);
        } catch (error) {
          _cancelled.remove(id);
          onFailure?.call(error);
        }
      }),
    );
  }
}
