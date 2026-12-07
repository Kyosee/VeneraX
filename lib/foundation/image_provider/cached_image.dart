import 'dart:async' show Future;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/io.dart';
import 'base_image_provider.dart';
import 'avif_fallback.dart';
import 'local_comic_image.dart';
import 'cached_image.dart' as image_provider;

class CachedImageProvider
    extends BaseImageProvider<image_provider.CachedImageProvider> {
  /// Image provider for normal image.
  ///
  /// [url] is the url of the image. Local file path is also supported.
  const CachedImageProvider(
    this.url, {
    this.headers,
    this.sourceKey,
    this.cid,
    this.fallbackToLocalCover = false,
  });

  final String url;

  final Map<String, String>? headers;

  final String? sourceKey;

  final String? cid;

  // Use local cover if network image fails to load.
  final bool fallbackToLocalCover;

  static int loadingCount = 0;

  static const _kMaxLoadingCount = 8;

  /// Discards both stored bytes and the decoded image for an explicit refresh.
  Future<void> refresh() async {
    if (!url.startsWith('file://')) {
      final effectiveUrl = AvifFallbackRegistry.instance.applyFallback(url);
      await CacheManager().delete(
        ImageDownloader.thumbnailCacheKey(effectiveUrl, sourceKey, cid),
      );
      if (effectiveUrl != url) await CacheManager().delete(diskCacheKey);
    }
    await evict();
  }

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    checkStop();
    while (loadingCount >= _kMaxLoadingCount) {
      await Future.delayed(const Duration(milliseconds: 100));
      checkStop();
    }
    loadingCount++;
    try {
      if (url.startsWith("file://")) {
        var file = File(url.substring(7));
        return await file.readAsBytes();
      }
      if (sourceKey != null &&
          cid != null &&
          LocalManager().isInitialized &&
          isRelativeComicCover(url)) {
        final localComic = LocalManager().find(
          cid!,
          ComicType.fromKey(sourceKey!),
        );
        if (localComic != null &&
            (url == localComic.cover || isRepairedComicCover(url))) {
          try {
            return await LocalComicImageProvider(
              localComic,
            ).load(chunkEvents, checkStop);
          } catch (_) {
            checkStop();
            // Keep the existing source refresh for an unavailable legacy cover.
            if (!url.startsWith('cover.') ||
                ComicType.fromKey(sourceKey!).comicSource?.loadComicInfo ==
                    null) {
              rethrow;
            }
          }
        }
      }
      await for (var progress in ImageDownloader.loadThumbnail(
        url,
        sourceKey,
        cid,
      )) {
        checkStop();
        chunkEvents.add(
          ImageChunkEvent(
            cumulativeBytesLoaded: progress.currentBytes,
            expectedTotalBytes: progress.totalBytes,
          ),
        );
        if (progress.imageBytes != null) {
          return progress.imageBytes!;
        }
      }
      throw "Error: Empty response body.";
    } catch (e) {
      checkStop();
      if (fallbackToLocalCover && sourceKey != null && cid != null) {
        final localComic = LocalManager().find(
          cid!,
          ComicType.fromKey(sourceKey!),
        );
        if (localComic != null) {
          var file = localComic.coverFile;
          if (await file.exists()) {
            var data = await file.readAsBytes();
            if (data.isNotEmpty) {
              return data;
            }
          }
        }
      }
      if (url.startsWith('file://') && e is FileSystemException) {
        throw ImageLoadingPermanentException(e.toString());
      }
      rethrow;
    } finally {
      loadingCount--;
    }
  }

  @override
  Future<CachedImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key => url + (sourceKey ?? "") + (cid ?? "");

  @override
  String get diskCacheKey =>
      ImageDownloader.thumbnailCacheKey(url, sourceKey, cid);

  @override
  String? get fallbackUrl => url;
}
