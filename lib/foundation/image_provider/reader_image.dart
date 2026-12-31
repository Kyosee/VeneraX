import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/file_type.dart';
import 'package:venera/utils/io.dart';
import 'package:venera/utils/translations.dart';
import 'avif_fallback.dart';
import 'base_image_provider.dart';
import 'comic_image_codec.dart';
import 'reader_image.dart' as image_provider;
import 'package:venera/foundation/appdata.dart';

/// Resolves the reader's translated variant without coupling the decision to
/// image loading. A non-null result is displayed immediately; otherwise a
/// ready local engine may continue the existing background translation path.
@visibleForTesting
Future<Uint8List?> resolveReaderTranslation({
  required Future<Uint8List?> Function() renderStored,
  required bool isEngineReady,
  required VoidCallback schedule,
}) async {
  final rendered = await renderStored();
  if (rendered != null) {
    return rendered;
  }
  if (isEngineReady) {
    schedule();
  }
  return null;
}

class ReaderImageProvider
    extends BaseImageProvider<image_provider.ReaderImageProvider> {
  /// Image provider for normal image.
  const ReaderImageProvider(
    this.imageKey,
    this.sourceKey,
    this.cid,
    this.eid,
    this.page, {
    this.enableResize = false,
    this.translationKey,
    this.legacyTranslationKey,
    this.translationConfig,
    this.translated = false,
    this.translationRevision = 0,
    this.comicTitle = '',
    this.comicCover = '',
    this.chapterTitle = '',
  });

  final String imageKey;

  final String? sourceKey;

  final String cid;

  final String eid;

  final int page;

  /// Cache key of the offline-translated variant of this page, or null when
  /// translation is off. When set, a cached or synced stored translation is
  /// shown before falling back to the original and background translation.
  final String? translationKey;

  /// The key this page's translation was stored under before [translationKey]
  /// switched to the page ordinal. Non-null only while [imageKey] is the one
  /// that wrote it, which is what makes the older row addressable at all.
  final String? legacyTranslationKey;

  /// This comic's own language pair + text-removal mode. Non-null exactly when
  /// [translationKey] is.
  final TranslationConfig? translationConfig;

  /// Whether the translated page is already known to exist. Only used to
  /// change the provider identity so the reader can swap the image in place
  /// once a background translation completes.
  final bool translated;
  final int translationRevision;

  final String comicTitle;
  final String comicCover;
  final String chapterTitle;

  @override
  final bool enableResize;

  /// Read processed dimensions from the header when the engine supports it.
  Future<Size> readDimensions(
    void Function() checkStop, {
    Future<ui.ImageDescriptor> Function(ui.ImmutableBuffer) readHeader =
        ui.ImageDescriptor.encoded,
  }) async {
    final chunks = StreamController<ImageChunkEvent>.broadcast();
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      checkStop();
      final bytes = await load(chunks, checkStop);
      checkStop();
      final size = await readAndroidAvifSize(bytes);
      if (size != null) {
        checkStop();
        return size;
      }
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      try {
        descriptor = await readHeader(buffer);
      } catch (_) {
        if (!isAvifImage(bytes)) rethrow;
        final codec = await decodeComicImage(bytes);
        ui.Image? image;
        try {
          checkStop();
          image = (await codec.getNextFrame()).image;
          checkStop();
          return Size(image.width.toDouble(), image.height.toDouble());
        } finally {
          image?.dispose();
          codec.dispose();
        }
      }
      checkStop();
      return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
      await chunks.close();
    }
  }

  Future<Uint8List> loadOriginal({
    void Function(ImageChunkEvent)? onChunk,
    void Function()? checkStop,
  }) async {
    Uint8List? imageBytes;
    if (imageKey.startsWith('file://')) {
      var file = File(imageKey);
      if (await file.exists()) {
        imageBytes = await readLocalPage(file);
      } else {
        throw "Error: File not found.";
      }
    } else {
      await for (var event in ImageDownloader.loadComicImage(
        imageKey,
        sourceKey,
        cid,
        eid,
      )) {
        checkStop?.call();
        onChunk?.call(
          ImageChunkEvent(
            cumulativeBytesLoaded: event.currentBytes,
            expectedTotalBytes: event.totalBytes,
          ),
        );
        if (event.imageBytes != null) {
          imageBytes = event.imageBytes;
          break;
        }
      }
    }
    if (imageBytes == null) {
      throw "Error: Empty response body.";
    }
    return imageBytes;
  }

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    var imageBytes = await loadOriginal(
      onChunk: chunkEvents.add,
      checkStop: checkStop,
    );
    if (translationKey != null) {
      var config = translationConfig ?? TranslationConfig.of(cid, sourceKey);
      var chapter = ImageTranslationService.chapterIdentity(
        cid: cid,
        sourceKey: sourceKey,
        eid: eid,
        config: config,
        comicTitle: comicTitle,
        comicCover: comicCover,
        chapterTitle: chapterTitle,
      );
      var translatedFile = await ImageTranslationService.instance
          .findTranslated(translationKey!, config.mode);
      if (translatedFile != null) {
        ImageTranslationService.instance.markTranslated(
          translationKey!,
          config.mode,
        );
        return await translatedFile.readAsBytes();
      }
      var rendered = await resolveReaderTranslation(
        renderStored: () => ImageTranslationService.instance.renderStoredPage(
          translationKey!,
          imageBytes,
          config.mode,
          chapter: chapter,
          legacyCacheKey: legacyTranslationKey,
        ),
        isEngineReady: ImageTranslationService.isReadyForLang(
          config.sourceLang,
        ),
        schedule: () {
          // No synced result exists, but local models are usable: show the
          // original for now and translate it in the background. When it lands
          // the provider cache is evicted and the next resolve picks it up.
          ImageTranslationService.instance.schedule(
            translationKey!,
            cid,
            sourceKey,
            imageBytes,
            config,
            () {
              ImageTranslationService.evictImage(this);
            },
            chapter: chapter,
            legacyCacheKey: legacyTranslationKey,
          );
        },
      );
      if (rendered != null) {
        return rendered;
      }
    }
    if (appdata.settings['enableCustomImageProcessing']) {
      var script = appdata.settings['customImageProcessing'].toString();
      if (!script.contains('function processImage')) {
        return imageBytes;
      }
      var func = JsEngine().runCode('''
        (() => {
          $script
          return processImage;
        })()
      ''');
      if (func is JSInvokable) {
        var autoFreeFunc = JSAutoFreeFunction(func);
        var result = autoFreeFunc([imageBytes, cid, eid, page, sourceKey]);
        if (result is Uint8List) {
          imageBytes = result;
        } else if (result is Future) {
          var futureResult = await result;
          if (futureResult is Uint8List) {
            imageBytes = futureResult;
          }
        } else if (result is Map) {
          var image = result['image'];
          if (image is Uint8List) {
            imageBytes = image;
          } else if (image is Future) {
            JSAutoFreeFunction? onCancel;
            if (result['onCancel'] is JSInvokable) {
              onCancel = JSAutoFreeFunction(result['onCancel']);
            }
            if (onCancel == null) {
              var futureImage = await image;
              if (futureImage is Uint8List) {
                imageBytes = futureImage;
              }
            } else {
              dynamic futureImage;
              image.then((value) {
                futureImage = value;
                futureImage ??= Uint8List(0);
              });
              while (futureImage == null) {
                try {
                  checkStop();
                } catch (e) {
                  onCancel([]);
                  rethrow;
                }
                await Future.delayed(Duration(milliseconds: 50));
              }
              if (futureImage is Uint8List) {
                imageBytes = futureImage;
              }
            }
          }
        }
      }
    }
    return imageBytes;
  }

  @override
  Future<ReaderImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key =>
      "$imageKey@$sourceKey@$cid@$eid@$enableResize"
      "${translationKey == null ? '' : '@tr:$translationKey:${translationConfig?.mode.token}:$translated:$translationRevision'}";

  /// [key] carries resize/translation state that never reaches the disk entry,
  /// so it cannot double as the eviction key.
  @override
  String get diskCacheKey => ImageDownloader.imageCacheKey(
    AvifFallbackRegistry.instance.applyFallback(imageKey),
    sourceKey,
    cid,
    eid,
  );

  /// A translated page is rendered locally, so a decode failure there says
  /// nothing about the server's encoding of the original.
  @override
  String? get fallbackUrl => translationKey == null ? imageKey : null;
}

/// The size a local page decodes to, read from the start of its file without
/// decoding it; null when that part does not settle it.
Future<Size?> readLocalImageSize(String path) async {
  RandomAccessFile? file;
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  try {
    if (path.startsWith('file://')) path = path.substring(7);
    file = await File(path).open();
    final head = await file.read(128 * 1024);
    if (!_headGivesDecodedSize(head)) return null;
    buffer = await ui.ImmutableBuffer.fromUint8List(head);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
  } catch (_) {
    return null;
  } finally {
    descriptor?.dispose();
    buffer?.dispose();
    await file?.close();
  }
}

/// Formats whose rotation, if any, is stated before the image data. A cut
/// off JPEG or PNG header fails to parse rather than giving a wrong size.
bool _headGivesDecodedSize(Uint8List head) {
  bool startsWith(int offset, List<int> bytes) {
    if (head.length < offset + bytes.length) return false;
    for (var i = 0; i < bytes.length; i++) {
      if (head[offset + i] != bytes[i]) return false;
    }
    return true;
  }

  if (startsWith(0, const [0xFF, 0xD8, 0xFF]) ||
      startsWith(0, const [0x89, 0x50, 0x4E, 0x47]) ||
      startsWith(0, 'GIF8'.codeUnits) ||
      startsWith(0, 'BM'.codeUnits)) {
    return true;
  }
  if (startsWith(0, 'RIFF'.codeUnits) && startsWith(8, 'WEBP'.codeUnits)) {
    // A WebP keeps its EXIF block after the image data.
    if (!startsWith(12, 'VP8X'.codeUnits)) return true;
    return head.length > 20 && (head[20] & 0x08) == 0;
  }
  return false;
}

/// Reads one page file from the local library.
///
/// Zero bytes does not mean the page is blank: on Android, a library kept in a
/// folder granted through the system file picker reports a failed read as zero
/// bytes rather than as an error. Retry first — that clears the transient
/// failures — then let the file's own size decide whether it is truly blank.
Future<Uint8List> readLocalPage(File file) async {
  const attempts = 3;
  for (var i = 0; i < attempts; i++) {
    if (i > 0) {
      await Future.delayed(Duration(milliseconds: 50 * i));
    }
    var bytes = await file.readAsBytes();
    if (bytes.isNotEmpty) {
      return bytes;
    }
  }
  int size;
  try {
    size = await file.length();
  } catch (_) {
    size = -1; // unknown: treat as a failed read, not as a blank file
  }
  if (size == 0) {
    throw ImageLoadingPermanentException(
      "${"Image file is empty".tl}: ${file.name}",
    );
  }
  throw "${"Failed to read image file".tl}: ${file.name}";
}
