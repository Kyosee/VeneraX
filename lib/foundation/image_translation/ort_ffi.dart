import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:venera/foundation/image_translation/ort_backend.dart';

part 'ort_providers.dart';

/// Minimal, synchronous binding to the ONNX Runtime C API.
///
/// The runtime library itself is bundled by the flutter_onnxruntime plugin
/// (onnxruntime.dll next to the exe on Windows, libonnxruntime.so in the APK,
/// ...). We bypass the plugin's platform channels entirely: its handlers run
/// inference on the platform thread and copy multi-MB tensors through the
/// message codec, which froze the UI. This binding is only ever used inside
/// the translation worker isolate, where blocking is fine.
///
/// The OrtApi struct is a stable, append-only table of function pointers; the
/// indices below were extracted from onnxruntime_c_api.h and are valid for
/// every 1.x release.
class OrtRuntime {
  OrtRuntime._(this._api, this._library);

  static OrtRuntime? _instance;

  final Pointer<Pointer<Void>> _api;
  final DynamicLibrary _library;

  static const _ortApiVersion = 16;

  // ONNXTensorElementDataType
  static const typeFloat32 = 1;
  static const typeInt64 = 7;

  static OrtRuntime open() {
    if (_instance != null) {
      return _instance!;
    }
    return _instance = _fromLibrary(_openLibrary());
  }

  static OrtRuntime _fromLibrary(DynamicLibrary lib) {
    // const OrtApiBase* OrtGetApiBase(); OrtApiBase = { GetApi, GetVersionString }
    var getApiBase = lib
        .lookupFunction<
          Pointer<Pointer<Void>> Function(),
          Pointer<Pointer<Void>> Function()
        >('OrtGetApiBase');
    var apiBase = getApiBase();
    var getApi = apiBase[0]
        .cast<NativeFunction<Pointer<Pointer<Void>> Function(Uint32)>>()
        .asFunction<Pointer<Pointer<Void>> Function(int)>();
    var api = getApi(_ortApiVersion);
    if (api == nullptr) {
      throw Exception('ONNX Runtime API version $_ortApiVersion unavailable');
    }
    return OrtRuntime._(api, lib);
  }

  static DynamicLibrary _openLibrary() {
    var candidates = <String Function()>[];
    if (Platform.isWindows || (Platform.isLinux && !Platform.isAndroid)) {
      final dir = File(Platform.resolvedExecutable).parent.path;
      final bundled = File(
        Platform.isWindows
            ? '$dir/onnxruntime.dll'
            : '$dir/lib/libonnxruntime.so.1',
      );
      if (bundled.existsSync()) return DynamicLibrary.open(bundled.path);
    }
    if (Platform.isWindows) {
      if (OrtProviders._testRoot.isNotEmpty) {
        candidates.add(() => '${OrtProviders._testRoot}/onnxruntime.dll');
      }
      candidates.add(() => 'onnxruntime.dll');
    } else if (Platform.isAndroid || Platform.operatingSystem == 'ohos') {
      candidates.add(() => 'libonnxruntime.so');
    } else if (Platform.isLinux) {
      // The bundle ships only the soname; it matches the copy the plugin
      // already loaded.
      candidates.add(() => 'libonnxruntime.so.1');
      candidates.add(() => 'libonnxruntime.so');
    } else {
      candidates.add(() => 'libonnxruntime.dylib');
    }
    Object? lastError;
    // On iOS/macOS the runtime may be statically linked into the process.
    if (Platform.isIOS ||
        Platform.isMacOS ||
        Platform.operatingSystem == 'ohos') {
      final process = DynamicLibrary.process();
      if (process.providesSymbol('OrtGetApiBase')) return process;
    }
    for (var candidate in candidates) {
      try {
        return DynamicLibrary.open(candidate());
      } catch (e) {
        lastError = e;
      }
    }
    throw Exception('Failed to load ONNX Runtime library: $lastError');
  }

  // --- OrtApi table indices (see class comment) ---
  static const _iGetErrorMessage = 2;
  static const _iCreateEnv = 3;
  static const _iCreateSession = 7;
  static const _iRun = 9;
  static const _iCreateSessionOptions = 10;
  static const _iSetSessionExecutionMode = 13;
  static const _iDisableMemPattern = 17;
  static const _iDisableCpuMemArena = 19;
  static const _iSetIntraOpNumThreads = 24;
  static const _iSessionGetInputCount = 30;
  static const _iSessionGetOutputCount = 31;
  static const _iSessionGetInputName = 36;
  static const _iSessionGetOutputName = 37;
  static const _iCreateTensorWithDataAsOrtValue = 49;
  static const _iGetTensorMutableData = 51;
  static const _iGetTensorElementType = 60;
  static const _iGetDimensionsCount = 61;
  static const _iGetDimensions = 62;
  static const _iGetTensorShapeElementCount = 64;
  static const _iGetTensorTypeAndShape = 65;
  static const _iCreateCpuMemoryInfo = 69;
  static const _iAllocatorFree = 76;
  static const _iGetAllocatorWithDefaultOptions = 78;
  static const _iReleaseEnv = 92;
  static const _iReleaseStatus = 93;
  static const _iReleaseMemoryInfo = 94;
  static const _iReleaseSession = 95;
  static const _iReleaseValue = 96;
  static const _iReleaseTensorTypeAndShapeInfo = 99;
  static const _iReleaseSessionOptions = 100;
  static const _iAddSessionConfigEntry = 130;
  static const _iAppendProvider = 216;

  // Cached typed function lookups.
  late final _getErrorMessage = _api[_iGetErrorMessage]
      .cast<NativeFunction<Pointer<Utf8> Function(Pointer<Void>)>>()
      .asFunction<Pointer<Utf8> Function(Pointer<Void>)>();
  late final _releaseStatus = _releaser(_iReleaseStatus);

  void Function(Pointer<Void>) _releaser(int index) {
    return _api[index]
        .cast<NativeFunction<Void Function(Pointer<Void>)>>()
        .asFunction<void Function(Pointer<Void>)>();
  }

  /// Throws if [status] is an error; releases it either way.
  void _check(Pointer<Void> status) {
    if (status == nullptr) return;
    var message = _getErrorMessage(status).toDartString();
    _releaseStatus(status);
    throw Exception('ONNX Runtime error: $message');
  }

  Pointer<Void>? _env;
  Pointer<Void>? _memoryInfo;
  Pointer<Void>? _allocator;

  void _releaseResources() {
    final info = _memoryInfo;
    if (info != null) _releaser(_iReleaseMemoryInfo)(info);
    _memoryInfo = null;
    final env = _env;
    if (env != null) _releaser(_iReleaseEnv)(env);
    _env = null;
  }

  Pointer<Void> get env {
    if (_env == null) {
      var createEnv = _api[_iCreateEnv]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Int32,
                Pointer<Utf8>,
                Pointer<Pointer<Void>>,
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(int, Pointer<Utf8>, Pointer<Pointer<Void>>)
          >();
      var out = calloc<Pointer<Void>>();
      var name = 'venera'.toNativeUtf8();
      try {
        _check(createEnv(3 /* ORT_LOGGING_LEVEL_ERROR */, name, out));
        _env = out.value;
      } finally {
        calloc.free(out);
        calloc.free(name);
      }
    }
    return _env!;
  }

  Pointer<Void> get memoryInfo {
    if (_memoryInfo == null) {
      var create = _api[_iCreateCpuMemoryInfo]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Int32, Int32, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(int, int, Pointer<Pointer<Void>>)
          >();
      var out = calloc<Pointer<Void>>();
      try {
        _check(create(0 /* OrtDeviceAllocator */, 0 /* default */, out));
        _memoryInfo = out.value;
      } finally {
        calloc.free(out);
      }
    }
    return _memoryInfo!;
  }

  Pointer<Void> get allocator {
    if (_allocator == null) {
      var get = _api[_iGetAllocatorWithDefaultOptions]
          .cast<
            NativeFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>
          >()
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>();
      var out = calloc<Pointer<Void>>();
      try {
        _check(get(out));
        _allocator = out.value;
      } finally {
        calloc.free(out);
      }
    }
    return _allocator!;
  }

  void allocatorFree(Pointer<Void> p) {
    var free = _api[_iAllocatorFree]
        .cast<
          NativeFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>
        >()
        .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Void>)>();
    _check(free(allocator, p));
  }
}

/// A typed input tensor for the OCR and dialogue detectors.
class OrtInput {
  OrtInput.float32(Float32List this.f32Data, this.shape)
    : i64Data = null,
      fill = null;
  OrtInput.int64(Int64List this.i64Data, this.shape)
    : f32Data = null,
      fill = null;
  OrtInput.fillFloat32(this.shape, void Function(Pointer<Float>, int) writer)
    : fill = writer,
      f32Data = null,
      i64Data = null;

  final Float32List? f32Data;
  final Int64List? i64Data;
  final void Function(Pointer<Float>, int)? fill;
  final List<int> shape;
}

/// One inference output: float data plus its shape. [data] is a copy owned by
/// Dart, safe to use after the run.
class OrtOutput {
  OrtOutput(this.data, this.shape);

  final Float32List data;
  final List<int> shape;
}

/// Synchronous inference session. Only use inside a worker isolate.
class OrtFfiSession {
  OrtFfiSession._(this._rt, this._session, this.inputNames, this.outputNames);

  final OrtRuntime _rt;
  final Pointer<Void> _session;
  final List<String> inputNames;
  final List<String> outputNames;

  static OrtFfiSession open(
    String modelPath, {
    TranslationBackend backend = TranslationBackend.cpu,
    bool requireProvider = false,
    int? intraOpThreads,
    bool disableMemPattern = false,
    bool disableCpuMemArena = false,
  }) {
    final rt = OrtProviders.runtime(backend);
    // Core ML uses ORT's default logger during registration, before CreateSession.
    final env = rt.env;
    var optionsOut = calloc<Pointer<Void>>();
    var sessionOut = calloc<Pointer<Void>>();
    Pointer<Void>? options;
    try {
      var createOptions = rt._api[OrtRuntime._iCreateSessionOptions]
          .cast<
            NativeFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>
          >()
          .asFunction<Pointer<Void> Function(Pointer<Pointer<Void>>)>();
      rt._check(createOptions(optionsOut));
      options = optionsOut.value;
      for (final index in [
        if (disableMemPattern || backend == TranslationBackend.directML)
          OrtRuntime._iDisableMemPattern,
        if (disableCpuMemArena) OrtRuntime._iDisableCpuMemArena,
      ]) {
        final disable = rt._api[index]
            .cast<NativeFunction<Pointer<Void> Function(Pointer<Void>)>>()
            .asFunction<Pointer<Void> Function(Pointer<Void>)>();
        rt._check(disable(options));
      }
      if (intraOpThreads != null) {
        var setThreads = rt._api[OrtRuntime._iSetIntraOpNumThreads]
            .cast<
              NativeFunction<Pointer<Void> Function(Pointer<Void>, Int32)>
            >()
            .asFunction<Pointer<Void> Function(Pointer<Void>, int)>();
        rt._check(
          setThreads(
            options,
            backend == TranslationBackend.xnnpack ? 1 : intraOpThreads,
          ),
        );
      }
      rt.appendProvider(options, backend, intraOpThreads ?? 1);
      if (requireProvider && backend != TranslationBackend.cpu) {
        rt.configure(options, 'session.disable_cpu_ep_fallback', '1');
      }

      // ORTCHAR_T is wchar_t (UTF-16) on Windows and char (UTF-8) elsewhere.
      Pointer<Void> pathPtr;
      if (Platform.isWindows) {
        var units = modelPath.codeUnits;
        var p = calloc<Uint16>(units.length + 1);
        p.asTypedList(units.length + 1)
          ..setRange(0, units.length, units)
          ..[units.length] = 0;
        pathPtr = p.cast();
      } else {
        pathPtr = modelPath.toNativeUtf8().cast();
      }
      try {
        var createSession = rt._api[OrtRuntime._iCreateSession]
            .cast<
              NativeFunction<
                Pointer<Void> Function(
                  Pointer<Void>,
                  Pointer<Void>,
                  Pointer<Void>,
                  Pointer<Pointer<Void>>,
                )
              >
            >()
            .asFunction<
              Pointer<Void> Function(
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Void>,
                Pointer<Pointer<Void>>,
              )
            >();
        rt._check(createSession(env, pathPtr, options, sessionOut));
      } finally {
        calloc.free(pathPtr);
      }
      var session = sessionOut.value;
      var inputNames = _names(
        rt,
        session,
        OrtRuntime._iSessionGetInputCount,
        OrtRuntime._iSessionGetInputName,
      );
      var outputNames = _names(
        rt,
        session,
        OrtRuntime._iSessionGetOutputCount,
        OrtRuntime._iSessionGetOutputName,
      );
      var result = OrtFfiSession._(rt, session, inputNames, outputNames);
      sessionOut.value = nullptr;
      return result;
    } finally {
      if (sessionOut.value != nullptr) {
        rt._releaser(OrtRuntime._iReleaseSession)(sessionOut.value);
      }
      if (options != null) {
        rt._releaser(OrtRuntime._iReleaseSessionOptions)(options);
      }
      calloc.free(optionsOut);
      calloc.free(sessionOut);
    }
  }

  static List<String> _names(
    OrtRuntime rt,
    Pointer<Void> session,
    int countIndex,
    int nameIndex,
  ) {
    var getCount = rt._api[countIndex]
        .cast<
          NativeFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>
        >()
        .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>();
    var getName = rt._api[nameIndex]
        .cast<
          NativeFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Size,
              Pointer<Void>,
              Pointer<Pointer<Utf8>>,
            )
          >
        >()
        .asFunction<
          Pointer<Void> Function(
            Pointer<Void>,
            int,
            Pointer<Void>,
            Pointer<Pointer<Utf8>>,
          )
        >();
    var countOut = calloc<Size>();
    var nameOut = calloc<Pointer<Utf8>>();
    try {
      rt._check(getCount(session, countOut));
      var names = <String>[];
      for (var i = 0; i < countOut.value; i++) {
        rt._check(getName(session, i, rt.allocator, nameOut));
        names.add(nameOut.value.toDartString());
        rt.allocatorFree(nameOut.value.cast());
      }
      return names;
    } finally {
      calloc.free(countOut);
      calloc.free(nameOut);
    }
  }

  /// Runs the session. Returns outputs in [requestedOutputs] order (all
  /// outputs when null). Blocking; worker isolate only.
  Map<String, OrtOutput> run(
    Map<String, OrtInput> inputs, {
    List<String>? requestedOutputs,
  }) {
    var outputs = requestedOutputs ?? outputNames;
    return _execute(inputs, outputs, (values) {
      var result = <String, OrtOutput>{};
      for (var i = 0; i < outputs.length; i++) {
        result[outputs[i]] = _mapOutput(values[i], (data, shape) {
          if (data is! Float32List) throw StateError('Expected float32 output');
          return OrtOutput(Float32List.fromList(data), shape);
        });
      }
      return result;
    });
  }

  /// Reads several tensors from one inference. Views are valid inside [read].
  T runMappedOutputs<T>(
    Map<String, OrtInput> inputs,
    List<String> names,
    T Function(List<(TypedData, List<int>)> tensors) read,
  ) => _execute(
    inputs,
    names,
    (values) => read([
      for (var value in values)
        _mapOutput(value, (data, shape) => (data, shape)),
    ]),
  );

  /// Runs the session and returns the argmax over the LAST row of a
  /// [rows, vocab]-shaped output, reading native memory directly. This is the
  /// hot path of greedy decoding: the full logits tensor (dozens of MB per
  /// step) is never copied into Dart.
  int runArgmaxLastRow(Map<String, OrtInput> inputs, String outputName) {
    return _execute(inputs, [outputName], (values) {
      var value = values[0];
      var (shape, elementCount, type) = _readShape(value);
      if (type != OrtRuntime.typeFloat32) {
        throw StateError('Expected float32 logits');
      }
      var vocab = shape.last;
      var dataOut = calloc<Pointer<Void>>();
      try {
        var getData = _rt._api[OrtRuntime._iGetTensorMutableData]
            .cast<
              NativeFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
              >
            >()
            .asFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >();
        _rt._check(getData(value, dataOut));
        var lastRow = (dataOut.value.cast<Float>() + (elementCount - vocab))
            .asTypedList(vocab);
        var best = 0;
        var bestScore = lastRow[0];
        for (var i = 1; i < vocab; i++) {
          if (lastRow[i] > bestScore) {
            bestScore = lastRow[i];
            best = i;
          }
        }
        return best;
      } finally {
        calloc.free(dataOut);
      }
    });
  }

  T _execute<T>(
    Map<String, OrtInput> inputs,
    List<String> outputs,
    T Function(List<Pointer<Void>> outputValues) read,
  ) {
    var rt = _rt;
    var inputCount = inputs.length;
    var nativeBuffers = <Pointer<Void>>[];
    var inputValues = calloc<Pointer<Void>>(inputCount);
    var inputNamePtrs = calloc<Pointer<Utf8>>(inputCount);
    var outputNamePtrs = calloc<Pointer<Utf8>>(outputs.length);
    var outputValues = calloc<Pointer<Void>>(outputs.length);
    var utf8Names = <Pointer<Utf8>>[];
    try {
      var createTensor = rt._api[OrtRuntime._iCreateTensorWithDataAsOrtValue]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Pointer<Void>, // memory info
                Pointer<Void>, // data
                Size, // data length in bytes
                Pointer<Int64>, // shape
                Size, // shape length
                Int32, // element type
                Pointer<Pointer<Void>>,
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              int,
              Pointer<Int64>,
              int,
              int,
              Pointer<Pointer<Void>>,
            )
          >();
      var index = 0;
      var valueOut = calloc<Pointer<Void>>();
      try {
        for (var entry in inputs.entries) {
          var input = entry.value;
          Pointer<Void> dataPtr;
          int byteLength;
          int elementType;
          if (input.fill case final fill?) {
            final count = input.shape.reduce((a, b) => a * b);
            final p = calloc<Float>(count);
            nativeBuffers.add(p.cast());
            fill(p, count);
            dataPtr = p.cast();
            byteLength = count * 4;
            elementType = OrtRuntime.typeFloat32;
          } else if (input.f32Data != null) {
            var data = input.f32Data!;
            var p = calloc<Float>(data.length);
            nativeBuffers.add(p.cast());
            p.asTypedList(data.length).setAll(0, data);
            dataPtr = p.cast();
            byteLength = data.length * 4;
            elementType = OrtRuntime.typeFloat32;
          } else {
            var data = input.i64Data!;
            var p = calloc<Int64>(data.length);
            nativeBuffers.add(p.cast());
            p.asTypedList(data.length).setAll(0, data);
            dataPtr = p.cast();
            byteLength = data.length * 8;
            elementType = OrtRuntime.typeInt64;
          }
          var shapePtr = calloc<Int64>(input.shape.length);
          shapePtr.asTypedList(input.shape.length).setAll(0, input.shape);
          nativeBuffers.add(shapePtr.cast());
          rt._check(
            createTensor(
              rt.memoryInfo,
              dataPtr,
              byteLength,
              shapePtr,
              input.shape.length,
              elementType,
              valueOut,
            ),
          );
          inputValues[index] = valueOut.value;
          var namePtr = entry.key.toNativeUtf8();
          utf8Names.add(namePtr);
          inputNamePtrs[index] = namePtr;
          index++;
        }
      } finally {
        calloc.free(valueOut);
      }
      for (var i = 0; i < outputs.length; i++) {
        var namePtr = outputs[i].toNativeUtf8();
        utf8Names.add(namePtr);
        outputNamePtrs[i] = namePtr;
        outputValues[i] = nullptr;
      }

      var runFn = rt._api[OrtRuntime._iRun]
          .cast<
            NativeFunction<
              Pointer<Void> Function(
                Pointer<Void>, // session
                Pointer<Void>, // run options
                Pointer<Pointer<Utf8>>, // input names
                Pointer<Pointer<Void>>, // input values
                Size,
                Pointer<Pointer<Utf8>>, // output names
                Size,
                Pointer<Pointer<Void>>, // output values
              )
            >
          >()
          .asFunction<
            Pointer<Void> Function(
              Pointer<Void>,
              Pointer<Void>,
              Pointer<Pointer<Utf8>>,
              Pointer<Pointer<Void>>,
              int,
              Pointer<Pointer<Utf8>>,
              int,
              Pointer<Pointer<Void>>,
            )
          >();
      rt._check(
        runFn(
          _session,
          nullptr,
          inputNamePtrs,
          inputValues,
          inputCount,
          outputNamePtrs,
          outputs.length,
          outputValues,
        ),
      );

      return read([for (var i = 0; i < outputs.length; i++) outputValues[i]]);
    } finally {
      var releaseValue = rt._releaser(OrtRuntime._iReleaseValue);
      for (var i = 0; i < inputCount; i++) {
        if (inputValues[i] != nullptr) releaseValue(inputValues[i]);
      }
      for (var i = 0; i < outputs.length; i++) {
        if (outputValues[i] != nullptr) releaseValue(outputValues[i]);
      }
      for (var p in nativeBuffers) {
        calloc.free(p);
      }
      for (var p in utf8Names) {
        calloc.free(p);
      }
      calloc.free(inputValues);
      calloc.free(inputNamePtrs);
      calloc.free(outputNamePtrs);
      calloc.free(outputValues);
    }
  }

  (List<int>, int, int) _readShape(Pointer<Void> value) {
    var rt = _rt;
    var infoOut = calloc<Pointer<Void>>();
    Pointer<Void>? info;
    try {
      var getInfo = rt._api[OrtRuntime._iGetTensorTypeAndShape]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
          >();
      rt._check(getInfo(value, infoOut));
      info = infoOut.value;

      var dimCountOut = calloc<Size>();
      var elementCountOut = calloc<Size>();
      var typeOut = calloc<Int32>();
      try {
        var getType = rt._api[OrtRuntime._iGetTensorElementType]
            .cast<
              NativeFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Int32>)
              >
            >()
            .asFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Int32>)
            >();
        rt._check(getType(info, typeOut));
        var getDimCount = rt._api[OrtRuntime._iGetDimensionsCount]
            .cast<
              NativeFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
              >
            >()
            .asFunction<Pointer<Void> Function(Pointer<Void>, Pointer<Size>)>();
        rt._check(getDimCount(info, dimCountOut));
        var dims = calloc<Int64>(dimCountOut.value);
        try {
          var getDims = rt._api[OrtRuntime._iGetDimensions]
              .cast<
                NativeFunction<
                  Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, Size)
                >
              >()
              .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Int64>, int)
              >();
          rt._check(getDims(info, dims, dimCountOut.value));
          var shape = List<int>.generate(dimCountOut.value, (i) => dims[i]);

          var getElementCount = rt._api[OrtRuntime._iGetTensorShapeElementCount]
              .cast<
                NativeFunction<
                  Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
                >
              >()
              .asFunction<
                Pointer<Void> Function(Pointer<Void>, Pointer<Size>)
              >();
          rt._check(getElementCount(info, elementCountOut));
          return (shape, elementCountOut.value, typeOut.value);
        } finally {
          calloc.free(dims);
        }
      } finally {
        calloc.free(dimCountOut);
        calloc.free(elementCountOut);
        calloc.free(typeOut);
      }
    } finally {
      if (info != null) {
        rt._releaser(OrtRuntime._iReleaseTensorTypeAndShapeInfo)(info);
      }
      calloc.free(infoOut);
    }
  }

  T _mapOutput<T>(
    Pointer<Void> value,
    T Function(TypedData data, List<int> shape) read,
  ) {
    var rt = _rt;
    var (shape, elementCount, type) = _readShape(value);
    var dataOut = calloc<Pointer<Void>>();
    try {
      var getData = rt._api[OrtRuntime._iGetTensorMutableData]
          .cast<
            NativeFunction<
              Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
            >
          >()
          .asFunction<
            Pointer<Void> Function(Pointer<Void>, Pointer<Pointer<Void>>)
          >();
      rt._check(getData(value, dataOut));
      return switch (type) {
        OrtRuntime.typeInt64 => read(
          dataOut.value.cast<Int64>().asTypedList(elementCount),
          shape,
        ),
        OrtRuntime.typeFloat32 => read(
          dataOut.value.cast<Float>().asTypedList(elementCount),
          shape,
        ),
        _ => throw StateError('Unexpected ONNX tensor element type $type'),
      };
    } finally {
      calloc.free(dataOut);
    }
  }

  void close() {
    _rt._releaser(OrtRuntime._iReleaseSession)(_session);
  }
}
