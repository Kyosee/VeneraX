import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/ort_backend.dart';
import 'package:venera/foundation/image_translation/ort_ffi.dart';

void main() {
  test('only compatible provider families are offered', () {
    expect(TranslationBackend.candidates('windows'), [
      TranslationBackend.cuda,
      TranslationBackend.directML,
    ]);
    expect(TranslationBackend.candidates('linux'), [TranslationBackend.cuda]);
    for (final os in ['ios', 'macos']) {
      expect(TranslationBackend.candidates(os), [
        TranslationBackend.coreML,
        TranslationBackend.xnnpack,
      ]);
    }
    expect(TranslationBackend.candidates('android'), [
      TranslationBackend.xnnpack,
      TranslationBackend.nnapi,
    ]);
    expect(TranslationBackend.candidates('ohos'), isEmpty);
    expect(TranslationBackend.candidates('unknown'), isEmpty);
    expect(OrtProviders.probe(TranslationBackend.auto), isFalse);
  });

  test('a foreign provider cannot touch the CPU library', () {
    final foreign = Platform.isWindows
        ? TranslationBackend.coreML
        : TranslationBackend.directML;
    expect(OrtProviders.probe(foreign), isFalse);
    expect(() => OrtProviders.runtime(foreign), throwsUnsupportedError);
  });

  const expected = String.fromEnvironment('VENERAX_TEST_ORT_PROVIDER');
  if (expected.isNotEmpty) {
    test('probe $expected from a cold start and return to CPU', () {
      final backend = TranslationBackend.values.byName(expected);
      addTearDown(OrtProviders.releaseResources);
      // A CPU warm-up would hide provider registration before CreateEnv.
      expect(OrtProviders.probe(backend), isTrue);
      OrtProviders.releaseResources();
      expect(OrtProviders.probe(backend), isTrue);
      OrtProviders.releaseResources();
      expect(OrtProviders.probe(TranslationBackend.cpu), isTrue);
    });
  }
}
