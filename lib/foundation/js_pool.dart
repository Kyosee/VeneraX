import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data' show TypedData;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart' show JSRef;
import 'package:venera/foundation/js_engine.dart';

class JSPool {
  static const _maxInstances = 4;
  final List<IsolateJsEngine> _instances = [];
  Future<void>? _initializing;

  static final JSPool _singleton = JSPool._internal();
  factory JSPool() => _singleton;
  JSPool._internal();

  Future<void> init() {
    _instances.removeWhere((worker) => worker.isClosed);
    if (_instances.length == _maxInstances) return Future.value();
    return _initializing ??= _initialize().whenComplete(() {
      _initializing = null;
    });
  }

  Future<void> _initialize() async {
    final buffer = await rootBundle.load('assets/init.js');
    final jsInit = Uint8List.sublistView(buffer);
    final workers = List.generate(
      _maxInstances - _instances.length,
      (_) => IsolateJsEngine(jsInit),
    );
    try {
      // Publish the batch only after every engine can accept work.
      await Future.wait(workers.map((worker) => worker.ready));
      if (workers.any((worker) => worker.isClosed)) {
        throw StateError('JS worker exited during initialization');
      }
      _instances.addAll(workers);
    } catch (_) {
      await Future.wait(workers.map((worker) => worker.close()));
      rethrow;
    }
  }

  Future<dynamic> execute(String jsFunction, List<dynamic> args) async {
    await init();
    var selectedInstance = _instances.first;
    for (final instance in _instances) {
      if (instance.pendingTasks < selectedInstance.pendingTasks) {
        selectedInstance = instance;
      }
    }
    return selectedInstance.execute(jsFunction, args);
  }

  @visibleForTesting
  int get workerCount => _instances.length;

  @visibleForTesting
  Future<void> reset() async {
    await _initializing;
    await Future.wait(_instances.map((worker) => worker.close()));
    _instances.clear();
  }
}

class _IsolateJsEngineInitParam {
  final SendPort sendPort;
  final Uint8List jsInit;
  final Duration promiseTimeout;

  _IsolateJsEngineInitParam(this.sendPort, this.jsInit, this.promiseTimeout);
}

class IsolateJsEngine {
  Isolate? _isolate;
  SendPort? _sendPort;
  final _receivePort = ReceivePort();
  final _ready = Completer<void>();
  final _exited = Completer<void>();
  late final Timer _startupTimer;

  int _counter = 0;
  final Map<int, Completer<dynamic>> _tasks = {};
  bool _isClosed = false;

  int get pendingTasks => _tasks.length;
  bool get isClosed => _isClosed;
  Future<void> get ready => _ready.future;

  IsolateJsEngine(
    Uint8List jsInit, {
    Duration promiseTimeout = const Duration(seconds: 30),
  }) {
    _receivePort.listen(_onMessage);
    _startupTimer = Timer(const Duration(seconds: 30), () {
      _isolate?.kill(priority: Isolate.immediate);
      _finish(TimeoutException('JS worker failed to start'));
    });
    unawaited(_spawn(jsInit, promiseTimeout));
  }

  Future<void> _spawn(Uint8List jsInit, Duration promiseTimeout) async {
    final port = _receivePort.sendPort;
    try {
      final isolate = await Isolate.spawn(
        _run,
        _IsolateJsEngineInitParam(port, jsInit, promiseTimeout),
        onError: port,
        onExit: port,
      );
      if (_exited.isCompleted) {
        isolate.kill(priority: Isolate.immediate);
      } else {
        _isolate = isolate;
      }
    } catch (error, stack) {
      _finish(error, stack);
    }
  }

  void _onMessage(dynamic message) {
    if (message is SendPort) {
      _startupTimer.cancel();
      _sendPort = message;
      _ready.complete();
      if (_isClosed) message.send(null);
    } else if (message is TaskResult) {
      final completer = _tasks.remove(message.id);
      if (message.error != null) {
        completer?.completeError(message.error!);
      } else {
        completer?.complete(message.result);
      }
    } else if (message is List) {
      // The isolate error port delivers a stringified error and stack.
      _finish(RemoteError(message[0].toString(), message[1].toString()));
    } else if (message == null) {
      _finish(StateError('JS worker exited'));
    }
  }

  void _finish(Object error, [StackTrace? stack]) {
    if (_exited.isCompleted) return;
    final closing = _isClosed;
    _isClosed = true;
    _startupTimer.cancel();
    _receivePort.close();
    _isolate = null;
    if (!_ready.isCompleted) _ready.completeError(error, stack);
    for (final completer in _tasks.values) {
      completer.completeError(error, stack);
    }
    _tasks.clear();
    if (closing && error is RemoteError) {
      _exited.completeError(error, error.stackTrace);
    } else {
      _exited.complete();
    }
  }

  // JS handles belong to one native runtime. Even a handle nested in a Dart
  // collection may pass SendPort.send, leaving a pointer to a foreign context.
  // Arguments are borrowed from the caller, results belong to this worker.
  static bool _hasRuntimeValues(Object? value, {bool release = false}) {
    final seen = Set<Object>.identity();
    var found = false;
    void visit(Object? item) {
      if (item is JSRef && seen.add(item)) {
        found = true;
        if (release) item.free();
      } else if (item is Future && seen.add(item)) {
        found = true;
        if (release) _releaseWhenSettled(item);
      } else if (item is List && item is! TypedData && seen.add(item)) {
        item.forEach(visit);
      } else if (item is Map && seen.add(item)) {
        item.keys.forEach(visit);
        item.values.forEach(visit);
      }
    }

    visit(value);
    return found;
  }

  static void _releaseWhenSettled(Future<dynamic> future) {
    void release(Object? value) {
      _hasRuntimeValues(value, release: true);
    }

    unawaited(future.then<void>(release, onError: release));
  }

  static Future<void> _run(_IsolateJsEngineInitParam params) async {
    final sendPort = params.sendPort;
    final port = ReceivePort();
    final engine = JsEngine();
    try {
      JsEngine.cacheJsInit(params.jsInit);
      await engine.init();
      sendPort.send(port.sendPort);
      await for (final message in port) {
        if (message == null) break;
        if (message is! Task) continue;
        try {
          final jsFunc = engine.runCode(message.jsFunction);
          if (jsFunc is! JSInvokable) {
            _hasRuntimeValues(jsFunc, release: true);
            throw Exception(
              "The provided code does not evaluate to a function.",
            );
          }
          try {
            final value = jsFunc.invoke(message.args);
            // A stalled promise must not block every later task or shutdown.
            final result = value is Future
                ? await value.timeout(
                    params.promiseTimeout,
                    onTimeout: () {
                      _releaseWhenSettled(value);
                      throw TimeoutException(
                        'JS promise did not settle',
                        params.promiseTimeout,
                      );
                    },
                  )
                : value;
            if (_hasRuntimeValues(result, release: true)) {
              throw ArgumentError(
                'A compute result cannot contain JS functions or nested promises.',
              );
            }
            sendPort.send(TaskResult(message.id, result, null));
          } finally {
            jsFunc.free();
          }
        } catch (e) {
          final reason = e.toString();
          _hasRuntimeValues(e, release: true);
          sendPort.send(TaskResult(message.id, null, reason));
        }
      }
    } finally {
      port.close();
      engine.dispose();
    }
  }

  Future<dynamic> execute(String jsFunction, List<dynamic> args) async {
    if (_sendPort == null) await ready;
    if (_isClosed) throw Exception("IsolateJsEngine is closed.");
    if (_hasRuntimeValues(args)) {
      throw ArgumentError(
        'Compute arguments cannot contain JS functions or promises.',
      );
    }
    final completer = Completer<dynamic>();
    final taskId = _counter++;
    _tasks[taskId] = completer;
    try {
      _sendPort!.send(Task(taskId, jsFunction, args));
    } catch (_) {
      _tasks.remove(taskId);
      rethrow;
    }
    return completer.future;
  }

  Future<void> close() {
    if (!_isClosed) {
      _isClosed = true;
      // The stop message follows already accepted tasks in the same port.
      _sendPort?.send(null);
    }
    return _exited.future;
  }
}

class Task {
  final int id;
  final String jsFunction;
  final List<dynamic> args;

  const Task(this.id, this.jsFunction, this.args);
}

class TaskResult {
  final int id;
  final Object? result;
  final String? error;

  const TaskResult(this.id, this.result, this.error);
}
