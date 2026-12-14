part of 'ort_ffi.dart';

/// Keep the CPU library independent of optional desktop provider packages.
abstract final class OrtProviders {
  static const _testRoot = bool.fromEnvironment('dart.vm.product')
      ? ''
      : String.fromEnvironment('VENERAX_TEST_ORT_DIR');
  static final _desktop = <TranslationBackend, OrtRuntime>{};
  static String? packageRoot;

  static OrtRuntime runtime(TranslationBackend backend) {
    if (backend == TranslationBackend.cpu) return OrtRuntime.open();
    if (!TranslationBackend.candidates(
      Platform.operatingSystem,
    ).contains(backend)) {
      throw UnsupportedError(
        'Unsupported ONNX execution provider: ${backend.name}',
      );
    }
    if (backend != TranslationBackend.directML &&
        backend != TranslationBackend.cuda) {
      return OrtRuntime.open();
    }
    return _desktop.putIfAbsent(backend, () {
      final dir = _testRoot.isEmpty ? packageRoot : _testRoot;
      if (dir == null) throw UnsupportedError('No local provider packages');
      final path = backend == TranslationBackend.cuda
          ? '$dir/cuda'
          : '$dir/directml';
      final library = File(
        '$path/${Platform.isWindows ? 'onnxruntime.dll' : 'libonnxruntime.so.1'}',
      );
      if (!library.existsSync()) {
        throw UnsupportedError('Optional ONNX Runtime is not installed');
      }
      // Load the bundled CPU runtime before either DLL with the same basename.
      OrtRuntime.open();
      if (backend == TranslationBackend.directML) {
        DynamicLibrary.open('$path/DirectML.dll');
      }
      return OrtRuntime._fromLibrary(DynamicLibrary.open(library.path));
    });
  }

  /// A provider can register successfully even when its driver is missing.
  static bool probe(TranslationBackend backend) {
    try {
      runtime(backend);
      final directory = Directory.systemTemp.createTempSync('venera-ort-');
      final file = File('${directory.path}/probe.onnx');
      try {
        // A single Relu(x) on float32 [1, 1, 2, 2], opset 13.
        file.writeAsBytesSync(
          base64Decode(
            'CAg6TwoMCgF4EgF5IgRSZWx1EgVwcm9iZVobCgF4EhYKFAgBEhAKAggBCgII'
            'AQoCCAIKAggCYhsKAXkSFgoUCAESEAoCCAEKAggBCgIIAgoCCAJCAhAN',
          ),
        );
        final session = OrtFfiSession.open(
          file.path,
          backend: backend,
          intraOpThreads: 1,
        );
        try {
          final input = OrtInput.float32(Float32List.fromList([-1, 0, 2, 3]), [
            1,
            1,
            2,
            2,
          ]);
          final y = session.run({'x': input})['y']?.data;
          return y != null &&
              y.length == 4 &&
              y[0] == 0 &&
              y[1] == 0 &&
              y[2] == 2 &&
              y[3] == 3;
        } finally {
          session.close();
        }
      } finally {
        if (file.existsSync()) file.deleteSync();
        directory.deleteSync();
      }
    } on Exception {
      return false;
    } on ArgumentError {
      return false;
    } on UnsupportedError {
      return false;
    } on StateError {
      return false;
    }
  }

  static List<TranslationBackend> available() => TranslationBackend.candidates(
    Platform.operatingSystem,
  ).where(probe).toList();
}

extension _ProviderOptions on OrtRuntime {
  void appendProvider(
    Pointer<Void> options,
    TranslationBackend backend,
    int threads,
  ) {
    if (backend == TranslationBackend.cpu) return;
    if (backend == TranslationBackend.xnnpack) {
      _appendXnnpack(options, threads);
      return;
    }
    if (backend == TranslationBackend.directML) {
      // DML requires sequential execution and the memory pattern disabled.
      final sequential = _api[OrtRuntime._iSetSessionExecutionMode]
          .cast<NativeFunction<Pointer<Void> Function(Pointer<Void>, Int32)>>()
          .asFunction<Pointer<Void> Function(Pointer<Void>, int)>();
      _check(sequential(options, 0));
    }
    final suffix = switch (backend) {
      TranslationBackend.directML => 'DML',
      TranslationBackend.cuda => 'CUDA',
      TranslationBackend.coreML => 'CoreML',
      TranslationBackend.nnapi => 'Nnapi',
      _ => throw UnsupportedError('Invalid provider ${backend.name}'),
    };
    final append = _library
        .lookupFunction<
          Pointer<Void> Function(Pointer<Void>, Int32),
          Pointer<Void> Function(Pointer<Void>, int)
        >('OrtSessionOptionsAppendExecutionProvider_$suffix');
    // Device 0 on desktop, default flags on mobile.
    _check(append(options, 0));
  }

  void _appendXnnpack(Pointer<Void> options, int threads) {
    final append = _api[OrtRuntime._iAppendProvider]
        .cast<
          NativeFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Utf8>,
              Pointer<Pointer<Utf8>>,
              Pointer<Pointer<Utf8>>,
              Size,
            )
          >
        >()
        .asFunction<
          Pointer<Void> Function(
            Pointer<Void>,
            Pointer<Utf8>,
            Pointer<Pointer<Utf8>>,
            Pointer<Pointer<Utf8>>,
            int,
          )
        >();
    using((arena) {
      final name = 'XNNPACK'.toNativeUtf8(allocator: arena);
      final keys = arena<Pointer<Utf8>>();
      final values = arena<Pointer<Utf8>>();
      keys.value = 'intra_op_num_threads'.toNativeUtf8(allocator: arena);
      values.value = '$threads'.toNativeUtf8(allocator: arena);
      _check(append(options, name, keys, values, 1));
    });
  }
}
