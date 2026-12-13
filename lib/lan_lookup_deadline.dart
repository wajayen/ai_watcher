import 'dart:async';

class LanLookupStopped implements Exception {
  const LanLookupStopped();
}

class LanLookupDeadline {
  LanLookupDeadline(Duration budget, this.isCurrent, {this.onCancel}) {
    _timer = Timer(budget, () {
      expired = true;
      cancel();
    });
  }
  final bool Function() isCurrent;
  final void Function()? onCancel;
  final _ended = Completer<void>();
  late final Timer _timer;
  bool expired = false;
  bool get active => !_ended.isCompleted && isCurrent();

  Future<T> wait<T>(Future<T> work, {Future<void> Function(T)? discard}) {
    return Future.any([
      work.then((value) async {
        if (!active) {
          if (discard != null) await discard(value);
          throw const LanLookupStopped();
        }
        return value;
      }),
      _ended.future.then<T>((_) => throw const LanLookupStopped()),
    ]);
  }

  void cancel() {
    if (_ended.isCompleted) return;
    _timer.cancel();
    _ended.complete();
    onCancel?.call();
  }
}
