import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:path/path.dart' as path;

typedef _NativeRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _DartRequest = Pointer<Utf8> Function(Pointer<Utf8>);
typedef _NativeFree = Void Function(Pointer<Utf8>);
typedef _DartFree = void Function(Pointer<Utf8>);

final DynamicLibrary _library = _openNativeLibrary();
final _DartRequest _request = _library
    .lookupFunction<_NativeRequest, _DartRequest>('DuanjuRequest');
final _DartFree _free = _library.lookupFunction<_NativeFree, _DartFree>(
  'DuanjuFree',
);

DynamicLibrary _openNativeLibrary() {
  if (Platform.isAndroid) return DynamicLibrary.open('libduanju_core.so');
  if (Platform.isWindows) {
    return DynamicLibrary.open(
      path.join(path.dirname(Platform.resolvedExecutable), 'duanju_core.dll'),
    );
  }
  if (Platform.isIOS) return DynamicLibrary.process();
  throw UnsupportedError('目前首版支援 Android 手機和 Windows 電腦');
}

String _nativeRequest(String body) {
  final input = body.toNativeUtf8();
  Pointer<Utf8> output = nullptr;
  try {
    output = _request(input);
    if (output == nullptr) throw StateError('本機核心沒有傳回結果');
    return output.toDartString();
  } finally {
    malloc.free(input);
    if (output != nullptr) _free(output);
  }
}

@pragma('vm:entry-point')
void _nativeWorkerMain(SendPort bootstrap) {
  final commands = ReceivePort();
  bootstrap.send(commands.sendPort);
  commands.listen((message) {
    final fields = message as List<Object?>;
    final id = fields[0] as int;
    final body = fields[1] as String;
    final response = fields[2] as SendPort;
    try {
      response.send([id, _nativeRequest(body)]);
    } catch (error) {
      response.send([
        id,
        jsonEncode({
          'protocolVersion': 1,
          'ok': false,
          'error': '本機核心處理失敗：$error',
          'code': 'native_worker',
        }),
      ]);
    }
  });
}

class NativeRequestTimeout extends TimeoutException {
  NativeRequestTimeout({required this.dispatched})
    : super(dispatched ? '原生請求執行逾時' : '原生請求排隊逾時');
  final bool dispatched;
}

class NativeRequestOverload extends StateError {
  NativeRequestOverload() : super('本機核心請求較多，請稍後重試');
}

enum NativeRequestLane { standard, control, lanPoll, lanStatus }

class NativeRequestPool {
  NativeRequestPool._() {
    _responses.listen(_receive);
    for (final worker in [
      ..._workers,
      _controlWorker,
      _lanPollWorker,
      _lanStatusWorker,
    ]) {
      worker.onFailure = () {
        final request = worker.current;
        if (request != null) {
          _finish(request, error: StateError('本機核心工作程序已結束，請確認操作結果後重試'));
        }
      };
    }
  }

  static final current = NativeRequestPool._();
  static const maxQueued = 64;
  final _responses = ReceivePort();
  final _workers = List.generate(2, (_) => _NativeWorker());
  final _controlWorker = _NativeWorker();
  final _lanPollWorker = _NativeWorker();
  final _lanStatusWorker = _NativeWorker();
  final _pending = <int, _PendingRequest>{};
  final _queue = <_PendingRequest>[];
  final _controls = <_PendingRequest>[];
  final _polls = <_PendingRequest>[];
  final _statuses = <_PendingRequest>[];
  List<_PendingRequest> _queueFor(NativeRequestLane lane) => switch (lane) {
    NativeRequestLane.standard => _queue,
    NativeRequestLane.control => _controls,
    NativeRequestLane.lanPoll => _polls,
    NativeRequestLane.lanStatus => _statuses,
  };
  int _nextID = 0;
  bool _closed = false;

  Future<String> request(
    String body, {
    bool control = false,
    NativeRequestLane lane = NativeRequestLane.standard,
    Duration timeout = const Duration(seconds: 70),
    Future<void> Function(String)? onAbandonedResult,
  }) {
    if (_closed) return Future.error(StateError('本機核心佇列已關閉'));
    final selectedLane = control ? NativeRequestLane.control : lane;
    final queue = _queueFor(selectedLane);
    final limit = switch (selectedLane) {
      NativeRequestLane.standard => maxQueued,
      NativeRequestLane.control => 16,
      _ => 2,
    };
    if (queue.length >= limit) {
      return Future.error(NativeRequestOverload());
    }
    final request = _PendingRequest(
      ++_nextID,
      body,
      selectedLane,
      onAbandonedResult,
    );
    _pending[request.id] = request;
    queue.add(request);
    request.timer = Timer(timeout, () => _expire(request));
    _pump();
    return request.completer.future;
  }

  void _pump() {
    if (_closed) return;
    for (final worker in [
      ..._workers,
      _controlWorker,
      _lanPollWorker,
      _lanStatusWorker,
    ]) {
      final queue = identical(worker, _controlWorker)
          ? _controls
          : identical(worker, _lanPollWorker)
          ? _polls
          : identical(worker, _lanStatusWorker)
          ? _statuses
          : _queue;
      if (worker.current != null || queue.isEmpty) continue;
      final request = queue.removeAt(0);
      worker.current = request;
      request.worker = worker;
      unawaited(_dispatch(worker, request));
    }
  }

  Future<void> _dispatch(_NativeWorker worker, _PendingRequest request) async {
    try {
      await worker.start();
      if (_closed || request.completer.isCompleted) {
        _finish(request);
        return;
      }
      if (worker.commands == null) throw StateError('本機核心工作程序已結束');
      request.dispatched = true;
      worker.commands!.send([request.id, request.body, _responses.sendPort]);
    } catch (error, stackTrace) {
      _finish(request, error: error, stackTrace: stackTrace);
    }
  }

  void _expire(_PendingRequest request) {
    if (request.completer.isCompleted) return;
    request.completer.completeError(
      NativeRequestTimeout(dispatched: request.dispatched),
    );
    if (request.worker == null) {
      _queueFor(request.lane).remove(request);
      _pending.remove(request.id);
      if (!request.finished.isCompleted) request.finished.complete();
      _pump();
    }
  }

  void _receive(Object? message) {
    if (message is! List || message.length != 2 || message[0] is! int) return;
    final request = _pending[message[0]];
    if (request != null) _finish(request, result: message[1] as String);
  }

  void _finish(
    _PendingRequest request, {
    String? result,
    Object? error,
    StackTrace? stackTrace,
  }) {
    if (_pending.remove(request.id) == null) return;
    request.timer?.cancel();
    if (!request.finished.isCompleted) request.finished.complete();
    if (identical(request.worker?.current, request)) {
      request.worker!.current = null;
    }
    if (!request.completer.isCompleted) {
      if (error != null) {
        request.completer.completeError(error, stackTrace);
      } else {
        request.completer.complete(result ?? '');
      }
    } else if (result != null && request.onAbandonedResult != null) {
      unawaited(request.onAbandonedResult!(result).catchError((Object _) {}));
    }
    Timer.run(_pump);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final request in _pending.values.toList()) {
      _finish(request, error: StateError('本機核心佇列已關閉'));
    }
    _queue.clear();
    _controls.clear();
    _polls.clear();
    _statuses.clear();
    for (final worker in [
      ..._workers,
      _controlWorker,
      _lanPollWorker,
      _lanStatusWorker,
    ]) {
      worker.stop();
    }
    _responses.close();
  }

  Future<void> drain() async {
    while (_pending.isNotEmpty) {
      await Future.wait(
        _pending.values.map((request) => request.finished.future).toList(),
      );
    }
  }
}

class _PendingRequest {
  _PendingRequest(this.id, this.body, this.lane, this.onAbandonedResult);
  final int id;
  final String body;
  final NativeRequestLane lane;
  final Future<void> Function(String)? onAbandonedResult;
  final completer = Completer<String>();
  final finished = Completer<void>();
  Timer? timer;
  _NativeWorker? worker;
  bool dispatched = false;
}

class _NativeWorker {
  void Function()? onFailure;
  ReceivePort? _events;
  Completer<void>? _boot;
  Isolate? isolate;
  SendPort? commands;
  _PendingRequest? current;
  Future<void>? _starting;

  Future<void> start() => _starting ??= _spawn();

  Future<void> _spawn() async {
    final events = ReceivePort();
    _events = events;
    final boot = Completer<void>();
    unawaited(boot.future.catchError((Object _) {}));
    _boot = boot;
    events.listen((message) {
      if (message is SendPort) {
        commands = message;
        if (!boot.isCompleted) boot.complete();
      } else {
        stop();
      }
    });
    try {
      isolate = await Isolate.spawn(
        _nativeWorkerMain,
        events.sendPort,
        onExit: events.sendPort,
        onError: events.sendPort,
        errorsAreFatal: true,
      );
      if (!identical(_events, events)) {
        isolate?.kill(priority: Isolate.immediate);
      }
      await boot.future.timeout(const Duration(seconds: 10));
    } catch (_) {
      stop();
      rethrow;
    }
  }

  void stop() {
    isolate?.kill(priority: Isolate.immediate);
    isolate = null;
    commands = null;
    _events?.close();
    _events = null;
    final boot = _boot;
    _boot = null;
    if (boot != null && !boot.isCompleted) {
      boot.completeError(StateError('本機核心工作程序啟動失敗'));
    }
    _starting = null;
    onFailure?.call();
  }
}
