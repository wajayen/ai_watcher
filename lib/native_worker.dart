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

late final DynamicLibrary _library = _openNativeLibrary();
late final _DartRequest _request = _library
    .lookupFunction<_NativeRequest, _DartRequest>('DuanjuRequest');
late final _DartFree _free = _library.lookupFunction<_NativeFree, _DartFree>(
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

class NativeRequestPool {
  NativeRequestPool._() {
    _responses.listen(_receive);
  }

  static final current = NativeRequestPool._();
  static const _workerCount = 2;
  final _responses = ReceivePort();
  final _workers = List.generate(_workerCount, (_) => _NativeWorker());
  final _controlWorker = _NativeWorker();
  final _pending = <int, _PendingRequest>{};
  int _nextID = 0;
  bool _closed = false;

  Future<String> request(String body, {bool control = false}) async {
    if (_closed) throw StateError('本機核心佇列已關閉');
    final worker = control
        ? _controlWorker
        : _workers.reduce(
            (first, second) => first.pending <= second.pending ? first : second,
          );
    await worker.start();
    if (_closed || worker.commands == null) {
      throw StateError('本機核心工作程序已結束，請重試');
    }
    worker.onFailure = () {
      final failed = _pending.entries
          .where((entry) => identical(entry.value.worker, worker))
          .toList();
      for (final entry in failed) {
        _pending.remove(entry.key);
        entry.value.completer.completeError(StateError('本機核心工作程序已結束，請重試'));
      }
      worker.pending = 0;
    };
    final id = ++_nextID;
    final completer = Completer<String>();
    _pending[id] = _PendingRequest(worker, completer);
    worker.pending++;
    worker.commands!.send([id, body, _responses.sendPort]);
    return completer.future;
  }

  void _receive(Object? message) {
    if (message is! List || message.length != 2 || message[0] is! int) return;
    final request = _pending.remove(message[0] as int);
    if (request == null) return;
    request.worker.pending--;
    request.completer.complete(message[1] as String);
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    for (final request in _pending.values) {
      if (!request.completer.isCompleted) {
        request.completer.completeError(StateError('本機核心佇列已關閉'));
      }
    }
    _pending.clear();
    for (final worker in [..._workers, _controlWorker]) {
      worker.stop();
    }
    _responses.close();
  }
}

class _PendingRequest {
  const _PendingRequest(this.worker, this.completer);
  final _NativeWorker worker;
  final Completer<String> completer;
}

class _NativeWorker {
  void Function()? onFailure;
  ReceivePort? _events;
  Completer<void>? _boot;
  Isolate? isolate;
  SendPort? commands;
  int pending = 0;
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
