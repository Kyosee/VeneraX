import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show FlutterError;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/js_pool.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  final pool = JSPool();
  late ByteData init;

  setUpAll(() async {
    init = await rootBundle.load('assets/init.js');
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMessageHandler(
      'flutter/assets',
      null,
    );
    await pool.reset();
  });

  test('concurrent first calls wait for the same four workers', () async {
    final ready = Completer<ByteData>();
    var loads = 0;
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (_) {
      loads++;
      return ready.future;
    });

    final results = Future.wait([
      for (var i = 0; i < 16; i++) pool.execute('(x) => x + 1', [i]),
    ]);
    expect(pool.workerCount, 0);
    ready.complete(init);
    expect(await results, List.generate(16, (i) => i + 1));
    expect(loads, 1);
    expect(pool.workerCount, 4);
  });

  test('sequential calls reuse the pool and distribute parallel work', () async {
    var loads = 0;
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      _,
    ) async {
      loads++;
      return init;
    });
    for (var i = 0; i < 12; i++) {
      expect(await pool.execute('(x) => x * 2', [i]), i * 2);
    }
    // Each worker gets one task per burst. Its JS global persists across calls.
    for (var round = 1; round <= 3; round++) {
      final values = await Future.wait([
        for (var i = 0; i < 4; i++)
          pool.execute('() => globalThis.n = (globalThis.n || 0) + 1', []),
      ]);
      expect(values, List.filled(4, round));
    }
    expect(loads, 1);
    expect(pool.workerCount, 4);
  });

  test('a failed asset load reaches all callers and allows retry', () async {
    var loads = 0;
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      _,
    ) async {
      if (++loads == 1) return null;
      return init;
    });
    await Future.wait([
      for (var i = 0; i < 3; i++)
        expectLater(pool.execute('() => 1', []), throwsA(isA<FlutterError>())),
    ]);
    expect(pool.workerCount, 0);
    expect(await pool.execute('() => 7', []), 7);
    expect(loads, 2);
    expect(pool.workerCount, 4);
  });

  test('a partially evaluated bootstrap is discarded before retry', () async {
    var loads = 0;
    binding.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (
      _,
    ) async {
      if (++loads == 1) {
        return ByteData.sublistView(
          utf8.encode('throw new Error("boot failed"); function compute() {}'),
        );
      }
      return init;
    });
    await expectLater(
      pool.execute('() => 1', []),
      throwsA(predicate((e) => e.toString().contains('boot failed'))),
    );
    expect(pool.workerCount, 0);
    expect(await pool.execute('() => 7', []), 7);
    expect(loads, 2);
    expect(pool.workerCount, 4);
  });

  test('foreground compute propagates results and exceptions', () async {
    final engine = JsEngine();
    await engine.init();
    addTearDown(engine.dispose);
    expect(
      await engine.runCode(
        'Promise.all([compute("x => x + 1", 1), compute("x => x * 2", 2)])',
      ),
      [2, 4],
    );
    expect(
      await engine.runCode(
        """compute("() => { throw new Error('expected'); }").catch(() => 17)""",
      ),
      17,
    );
    expect(await engine.runCode('compute("() => 8")'), 8);
    expect(
      await engine.runCode(
        'compute("x => x", {f: () => 1}).catch(() => "invalid")',
      ),
      'invalid',
    );
    expect(
      await engine.runCode(
        'compute("x => x", new Uint8Array([3, 4, 5]).buffer)',
      ),
      Uint8List.fromList([3, 4, 5]),
    );
    expect(pool.workerCount, 4);
  });

  test(
    'worker settles JS promises before crossing the isolate boundary',
    () async {
      expect(
        await pool
            .execute('async (x) => x + 1', [3])
            .timeout(const Duration(seconds: 5)),
        4,
      );
      await expectLater(
        pool.execute(
          'async () => { await Promise.resolve(); throw new Error("rejected"); }',
          [],
        ),
        throwsA(contains('rejected')),
      );
      expect(await pool.execute('() => 7', []), 7);
    },
  );

  test(
    'failed transfers and script errors release their tasks and JS handles',
    () async {
      final worker = IsolateJsEngine(Uint8List.sublistView(init));
      addTearDown(worker.close);
      final port = ReceivePort();
      addTearDown(port.close);
      await worker.ready;
      await expectLater(worker.execute('x => x', [port]), throwsArgumentError);
      await expectLater(
        worker.execute('({f: () => 1})', []),
        throwsA(contains('function')),
      );
      await expectLater(
        worker.execute('() => ({f: () => 1})', []),
        throwsA(contains('cannot contain JS functions')),
      );
      await expectLater(
        worker.execute('() => ({p: Promise.resolve(() => 1)})', []),
        throwsA(contains('nested promises')),
      );
      await expectLater(
        worker.execute('() => {throw "failed"}', []),
        throwsA('failed'),
      );
      expect(worker.pendingTasks, 0);
      final result = worker.execute('() => 42', []);
      final closed = worker.close();
      expect(await result, 42);
      await closed;
      await worker.close();
      await expectLater(worker.execute('() => 0', []), throwsException);
    },
  );

  test(
    'closing during startup settles waiting calls and releases the worker',
    () async {
      final worker = IsolateJsEngine(Uint8List.sublistView(init));
      final result = worker.execute('() => 1', []);
      final closed = worker.close();
      await expectLater(result, throwsException);
      await closed;
      expect(worker.pendingTasks, 0);
      expect(worker.isClosed, isTrue);
    },
  );

  test('a stalled promise cannot strand queued work or shutdown', () async {
    final worker = IsolateJsEngine(
      Uint8List.sublistView(init),
      promiseTimeout: const Duration(milliseconds: 100),
    );
    await worker.ready;
    final stalled = worker.execute('() => new Promise(() => {})', []);
    final next = worker.execute('() => 42', []);
    final closed = worker.close();
    await expectLater(
      stalled.timeout(const Duration(seconds: 2)),
      throwsA(contains('TimeoutException')),
    );
    expect(await next, 42);
    await closed;
    expect(worker.pendingTasks, 0);
  });

  test('a late result releases JS handles after the timeout', () async {
    final worker = IsolateJsEngine(
      Uint8List.sublistView(init),
      promiseTimeout: const Duration(milliseconds: 100),
    );
    addTearDown(worker.close);
    await expectLater(
      worker.execute(
        '() => new Promise(resolve => {globalThis.finish = resolve;})',
        [],
      ),
      throwsA(contains('TimeoutException')),
    );
    expect(await worker.execute('() => {finish(() => 1); return 2;}', []), 2);
    expect(await worker.execute('() => 3', []), 3);
    await worker.close();
  });
}
