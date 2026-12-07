import 'dart:async' show Future;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/network/images.dart';
import '../history.dart';
import 'base_image_provider.dart';
import 'history_image_provider.dart' as image_provider;
import 'local_comic_image.dart';

class HistoryImageProvider
    extends BaseImageProvider<image_provider.HistoryImageProvider> {
  /// Image provider for normal image.
  ///
  /// [url] is the url of the image. Local file path is also supported.
  const HistoryImageProvider(this.history);

  final History history;

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async {
    var url = history.cover;
    final relativeCover = isRelativeComicCover(url);
    final localComic =
        LocalManager().isInitialized &&
            (history.type == ComicType.local || relativeCover || url.isEmpty)
        ? LocalManager().find(history.id, history.type) ??
              (history.type == ComicType.local
                  ? LocalManager().findSyncedCopy(history.id, history.title)
                  : null)
        : null;
    // A later repair can replace the registered cover without rewriting history.
    if (history.type == ComicType.local ||
        url.isEmpty ||
        (relativeCover &&
            (!url.contains('/') ||
                isRepairedComicCover(url) ||
                url == localComic?.cover))) {
      if (localComic != null) {
        // Delegate to the local provider so a missing/renamed cover file falls
        // back to scanning the comic directory (issue #38) instead of throwing
        // and leaving the history tile blank.
        return LocalComicImageProvider(localComic).load(chunkEvents, checkStop);
      }
      if (history.type == ComicType.local) {
        // A local-type history entry whose comic is gone (deleted, or synced
        // from another device — local files never travel with WebDAV sync,
        // issue #139). There is no source to re-fetch a cover from; fail
        // cleanly instead of "Comic source not found".
        throw "Local comic not found.";
      }
      var comicSource =
          history.type.comicSource ?? (throw "Comic source not found.");
      var comic = await comicSource.loadComicInfo!(history.id);
      checkStop();
      url = comic.data.cover;
      history.cover = url;
      // Keep the row's list visibility: this fetch can land after the user
      // deleted the record, and a plain add would put it back (issue #270).
      final current = HistoryManager().find(history.id, history.type);
      if (current != null) {
        current.cover = url;
        HistoryManager().updateHistoryKeepingVisibility(current);
      }
    }
    await for (var progress in ImageDownloader.loadThumbnail(
      url,
      history.type.sourceKey,
      history.id,
    )) {
      checkStop();
      chunkEvents.add(ImageChunkEvent(
        cumulativeBytesLoaded: progress.currentBytes,
        expectedTotalBytes: progress.totalBytes,
      ));
      if (progress.imageBytes != null) {
        return progress.imageBytes!;
      }
    }
    throw "Error: Empty response body.";
  }

  @override
  Future<HistoryImageProvider> obtainKey(ImageConfiguration configuration) {
    return SynchronousFuture(this);
  }

  @override
  String get key => "history${history.id}${history.type.value}";

  /// [load] resolves a missing cover and writes it back to [History.cover]
  /// before downloading, so this matches what was actually fetched.
  @override
  String get diskCacheKey => ImageDownloader.thumbnailCacheKey(
    history.cover,
    history.type.sourceKey,
    history.id,
  );

  @override
  String? get fallbackUrl => history.cover;
}
