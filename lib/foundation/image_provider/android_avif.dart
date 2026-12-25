import 'dart:ffi';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:ffi/ffi.dart';

typedef AvifPixels = ({int width, int height, Uint8List pixels});

const maxAvifPixels = 32 * 1024 * 1024;

/// Worker isolate only. Even opening the Android decoder can block on a codec.
/// Older Android versions and unsupported AVIF profiles use the software path.
AvifPixels? decodeAndroidAvif(Uint8List bytes, {required bool headerOnly}) {
  if (!Platform.isAndroid) return null;
  DynamicLibrary? library;
  try {
    final lib = DynamicLibrary.open('libjnigraphics.so');
    library = lib;
    final create = lib
        .lookupFunction<
          Int32 Function(Pointer<Uint8>, Size, Pointer<Pointer<Void>>),
          int Function(Pointer<Uint8>, int, Pointer<Pointer<Void>>)
        >('AImageDecoder_createFromBuffer');
    final dispose = lib
        .lookupFunction<
          Void Function(Pointer<Void>),
          void Function(Pointer<Void>)
        >('AImageDecoder_delete');
    return using((arena) {
      final data = arena<Uint8>(bytes.length);
      data.asTypedList(bytes.length).setAll(0, bytes);
      final out = arena<Pointer<Void>>();
      if (create(data, bytes.length, out) != 0 || out.value == nullptr) {
        return null;
      }
      final decoder = out.value;
      try {
        final header = lib
            .lookupFunction<
              Pointer<Void> Function(Pointer<Void>),
              Pointer<Void> Function(Pointer<Void>)
            >('AImageDecoder_getHeaderInfo')(decoder);
        int dimension(String name) =>
            lib.lookupFunction<
              Int32 Function(Pointer<Void>),
              int Function(Pointer<Void>)
            >('AImageDecoderHeaderInfo_get$name')(header);
        var width = dimension('Width');
        var height = dimension('Height');
        if (width <= 0 || height <= 0) {
          throw const FormatException('Invalid AVIF dimensions');
        }
        if (headerOnly) {
          return (width: width, height: height, pixels: Uint8List(0));
        }

        int set(String name, int value) =>
            lib.lookupFunction<
              Int32 Function(Pointer<Void>, Int32),
              int Function(Pointer<Void>, int)
            >('AImageDecoder_set$name')(decoder, value);
        // Request straight RGBA_8888 in ADATASPACE_SRGB, like the software decoder.
        final straight = lib
            .lookupFunction<
              Int32 Function(Pointer<Void>, Bool),
              int Function(Pointer<Void>, bool)
            >('AImageDecoder_setUnpremultipliedRequired');
        if (set('AndroidBitmapFormat', 1) != 0 ||
            set('DataSpace', 142671872) != 0 ||
            straight(decoder, true) != 0) {
          return null;
        }
        // Keep oversized strips readable within the software decoder's budget.
        if (width * height > maxAvifPixels) {
          final scale = math.sqrt(maxAvifPixels / (width * height));
          width = math.max(1, (width * scale).floor());
          height = math.max(1, (height * scale).floor());
          final resize = lib
              .lookupFunction<
                Int32 Function(Pointer<Void>, Int32, Int32),
                int Function(Pointer<Void>, int, int)
              >('AImageDecoder_setTargetSize');
          if (width * height > maxAvifPixels ||
              resize(decoder, width, height) != 0) {
            return null;
          }
        }
        final decode = lib
            .lookupFunction<
              Int32 Function(Pointer<Void>, Pointer<Uint8>, Size, Size),
              int Function(Pointer<Void>, Pointer<Uint8>, int, int)
            >('AImageDecoder_decodeImage');
        final stride = width * 4;
        final length = stride * height;
        final pixels = arena<Uint8>(length);
        if (decode(decoder, pixels, stride, length) != 0) return null;
        return (
          width: width,
          height: height,
          pixels: Uint8List.fromList(pixels.asTypedList(length)),
        );
      } finally {
        dispose(decoder);
      }
    });
  } on ArgumentError {
    // The NDK image decoder API was added in Android 11.
    return null;
  } finally {
    library?.close();
  }
}
