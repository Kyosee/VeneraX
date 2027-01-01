import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/utils/image.dart';

import 'fixtures/download_png.dart';

class _TrackedEngine extends FlutterQjs {
  int closes = 0;
  bool dispatchStopped = false;
  bool? stoppedBeforeClose;

  @override
  Future<void> dispatch() async {
    await super.dispatch();
    dispatchStopped = true;
  }

  @override
  void close() {
    closes++;
    stoppedBeforeClose = dispatchStopped;
    super.close();
  }
}

class _FailingBridgeEngine extends _TrackedEngine {
  @override
  dynamic evaluate(String command, {String? name, int? evalFlags}) {
    // The first evaluation creates the setter used to install sendMessage.
    return super.evaluate('() => { throw new Error("install failed"); }');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final png = downloadPng();
  late String initJs;

  setUpAll(() async {
    initJs = await rootBundle.loadString('assets/init.js');
  });

  Future<Uint8List> run(
    String script, {
    String? init,
    _TrackedEngine? using,
  }) async {
    final engine = using ?? _TrackedEngine();
    try {
      return await runImageScript(
        engine,
        Image.empty(3, 2),
        init ?? initJs,
        script,
      );
    } finally {
      expect(engine.closes, 1);
      expect(engine.stoppedBeforeClose, isTrue);
    }
  }

  test(
    'assignment completion values cannot leak a function on close',
    () async {
      final data = await run(
        'var modifyImage; modifyImage = img => img // trailing comment',
      );
      final result = await Image.decodeImage(data);
      expect((result.width, result.height), (3, 2));
    },
  );

  test('bridge installation errors free the setter before close', () async {
    await expectLater(
      run('', using: _FailingBridgeEngine()),
      throwsA(predicate((e) => e.toString().contains('install failed'))),
    );
  });

  test('a failed initializer closes its own runtime', () async {
    await expectLater(
      run('', init: 'throw new Error("init failed")'),
      throwsA(predicate((e) => e.toString().contains('init failed'))),
    );
  });

  test('syntax errors and processing errors close the runtime', () async {
    await expectLater(run('function modifyImage('), throwsA(isA<JSError>()));
    await expectLater(
      run('function modifyImage() { throw new Error("script failed"); }'),
      throwsA(predicate((e) => e.toString().contains('script failed'))),
    );
    await expectLater(
      run('function modifyImage() { return {key: () => 0}; }'),
      throwsA(isA<FormatException>()),
    );
  });

  test('encoding failures close the runtime', () async {
    await expectLater(
      run('function modifyImage(img) { return img.copyRange(0, 0, 0, 1); }'),
      throwsA(isA<ArgumentError>()),
    );
  });

  test(
    'repeated failures release all worker slots and later pages are intact',
    () async {
      await Future.wait(
        List.generate(
          4,
          (_) => expectLater(
            modifyImageWithScript(
              png,
              'function modifyImage() { throw new Error("failed"); }',
            ),
            throwsA(predicate((e) => e.toString().contains('failed'))),
          ),
        ),
      );
      final original = await Image.decodeImage(png);
      final output = await Future.wait(
        List.generate(
          6,
          (i) => modifyImageWithScript(
            png,
            'function modifyImage(img) { return img.copyRange($i, 1, 5, 3); }',
          ),
        ),
      ).timeout(const Duration(seconds: 12));
      for (var i = 0; i < output.length; i++) {
        final image = await Image.decodeImage(output[i]);
        expect((image.width, image.height), (5, 3));
        expect(
          image.getPixelAtIndex(0).value,
          original.getPixelAtIndex(original.width + i).value,
        );
      }
    },
  );
}
