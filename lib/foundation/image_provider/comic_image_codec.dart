import 'dart:async';
import 'dart:isolate';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/painting.dart' show ImageDecoderCallback;
import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:venera/utils/file_type.dart';

import 'android_avif.dart';

// Flutter's AndroidImageGenerator blocks the UI thread waiting for the header
// on the IO thread. This also affects header-only adaptive layout probes.
bool get _useAndroidDecoder => defaultTargetPlatform == TargetPlatform.android;

Future<ui.Size?> readAndroidAvifSize(Uint8List bytes) async {
  if (!_useAndroidDecoder || !isAvifImage(bytes)) return null;
  final page = await _backgroundPixels(bytes, headerOnly: true);
  return ui.Size(page.width.toDouble(), page.height.toDouble());
}

Future<ui.Codec> decodeComicImage(
  Uint8List bytes, {
  ImageDecoderCallback decode = ui.instantiateImageCodecWithSize,
  ui.TargetImageSizeCallback? getTargetSize,
}) async {
  final avif = isAvifImage(bytes);
  if (!avif || !_useAndroidDecoder) {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    if (!avif) return decode(buffer, getTargetSize: getTargetSize);
    try {
      // Some engines accept the header but cannot decompress the first frame.
      return await _prime(await decode(buffer, getTargetSize: getTargetSize));
    } catch (_) {
      // Retry below with the software decoder.
    }
  }
  final page = await _backgroundPixels(bytes);
  final raw = await ui.ImmutableBuffer.fromUint8List(page.pixels);
  ui.ImageDescriptor? descriptor;
  try {
    descriptor = ui.ImageDescriptor.raw(
      raw,
      width: page.width,
      height: page.height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final size = getTargetSize?.call(page.width, page.height);
    return await _prime(
      await descriptor.instantiateCodec(
        targetWidth: size?.width,
        targetHeight: size?.height,
      ),
    );
  } finally {
    descriptor?.dispose();
    raw.dispose();
  }
}

Future<ui.Codec> _prime(ui.Codec codec) async {
  try {
    return _PrimedCodec(codec, await codec.getNextFrame());
  } catch (_) {
    codec.dispose();
    rethrow;
  }
}

class _PrimedCodec implements ui.Codec {
  _PrimedCodec(this._codec, this._first);

  final ui.Codec _codec;
  ui.FrameInfo? _first;

  @override
  int get frameCount => _codec.frameCount;
  @override
  int get repetitionCount => _codec.repetitionCount;

  @override
  Future<ui.FrameInfo> getNextFrame() async {
    final first = _first;
    _first = null;
    return first ?? await _codec.getNextFrame();
  }

  @override
  void dispose() {
    _first?.image.dispose();
    _first = null;
    _codec.dispose();
  }
}

// Serialize full-size buffers during reader prefetch. If Android stalls,
// don't queue more native workers behind the one still in flight.
Future<void> _avifQueue = Future<void>.value();
bool _nativeBusy = false;

Future<AvifPixels> _backgroundPixels(
  Uint8List bytes, {
  bool headerOnly = false,
}) async {
  final previous = _avifQueue;
  final finished = Completer<void>();
  _avifQueue = finished.future;
  await previous;
  try {
    if (_useAndroidDecoder && !_nativeBusy) {
      _nativeBusy = true;
      final native =
          await Isolate.run(() {
                final decoded = decodeAndroidAvif(
                  bytes,
                  headerOnly: headerOnly,
                );
                if (decoded != null) _premultiply(decoded.pixels);
                return decoded;
              })
              .whenComplete(() => _nativeBusy = false)
              .timeout(const Duration(seconds: 5), onTimeout: () => null);
      if (native != null) return native;
    }
    final script = await rootBundle.loadString('assets/avif/decode.js');
    return await Isolate.run(() => _decodePixels(script, bytes));
  } finally {
    finished.complete();
  }
}

Future<AvifPixels> _decodePixels(String script, Uint8List bytes) async {
  final engine = FlutterQjs(
    stackSize: 2 * 1024 * 1024,
    memoryLimit: 512 * 1024 * 1024,
  );
  unawaited(engine.dispatch());
  JSInvokable? decode;
  try {
    engine.evaluate(script);
    decode = engine.evaluate('decodeAvifPage') as JSInvokable;
    final page = await decode([bytes, maxAvifPixels]) as Map;
    final width = page['width'] as int;
    final height = page['height'] as int;
    final pixels = page['pixels'] as Uint8List;
    if (width <= 0 ||
        height <= 0 ||
        width * height > maxAvifPixels ||
        pixels.length != width * height * 4) {
      throw const FormatException('Invalid AVIF dimensions');
    }
    _premultiply(pixels);
    return (width: width, height: height, pixels: pixels);
  } finally {
    decode?.free();
    engine.port.close();
    engine.close();
  }
}

// ImageDescriptor.raw expects premultiplied RGBA.
void _premultiply(Uint8List pixels) {
  for (var i = 0; i < pixels.length; i += 4) {
    final alpha = pixels[i + 3];
    if (alpha == 255) continue;
    for (var channel = i; channel < i + 3; channel++) {
      pixels[channel] = (pixels[channel] * alpha + 127) ~/ 255;
    }
  }
}
