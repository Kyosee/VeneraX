import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/history_image_provider.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/images.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/base_image_provider.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/utils/translations.dart';

class _CachedPage implements File {
  _CachedPage(this.bytes);

  final Uint8List bytes;
  @override
  String get path => 'reader-test-cache.png';
  @override
  Future<Uint8List> readAsBytes() async => bytes;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PageCache implements CacheManager {
  _PageCache(this.keys, this.page);

  final Set<String> keys;
  final File page;
  final calls = <String>[];
  final thumbnails = <String, File>{};
  final misses = <String>{};
  @override
  Future<File?> findCache(String key, [int duration = 604800000]) async {
    calls.add(key);
    final thumbnail = thumbnails[key];
    if (thumbnail != null) return thumbnail;
    if (misses.contains(key)) return null;
    throw StateError('Unexpected network thumbnail: $key');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sourceKey = 'local_cover_routing_test';
  const comicId = 'four-page-strip';
  const chapterId = 'chapter';
  final images = [
    for (var page = 1; page <= 4; page++)
      'https://reader-test.invalid/$page.png',
  ];
  late Directory temp;
  late ComicSource source;
  var detailsRequests = 0;

  setUpAll(() async {
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('local-cover-routing-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    debugDefaultTargetPlatformOverride = null;
    source = ComicSource(
      'Issue 402 chapter probe',
      sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (id) async {
        detailsRequests++;
        return Res(
          ComicDetails.fromJson({
            'title': 'Cover test',
            'cover': 'https://example.invalid/refreshed.png',
            'comicId': id,
            'sourceKey': sourceKey,
            'tags': <String, List<String>>{},
          }),
        );
      },
      null,
      (id, chapter) async {
        return Res(List<String>.of(images));
      },
      (image, cid, eid) async {
        // Cache hits still run this hook; fail before any HTTP fallback.
        throw const HttpException('Network is disabled in this test');
      },
      null,
      '',
      '',
      '1.0.0',
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      null,
      false,
      false,
      null,
      null,
    );
    ComicSourceManager().add(source);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.green, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final pixels = await picture.toImage(300, 900);
    final bytes = await pixels.toByteData(format: ui.ImageByteFormat.png);
    pixels.dispose();
    picture.dispose();
    CacheManager.instance = _PageCache({
      for (final image in images)
        ImageDownloader.imageCacheKey(image, sourceKey, comicId, chapterId),
    }, _CachedPage(bytes!.buffer.asUint8List()));
  });

  setUp(() async {
    final cache = CacheManager.instance as _PageCache;
    cache.calls.clear();
    cache.thumbnails.clear();
    cache.misses.clear();
    detailsRequests = 0;
    final local = LocalComic(
      id: 'local-cover',
      title: 'Local cover',
      subtitle: '',
      tags: const [],
      directory: '${temp.path}/cover-book',
      chapters: null,
      cover: '.redownload-123/cover.png',
      comicType: ComicType(source.intKey),
      downloadedChapters: const [],
      createdAt: DateTime(2026),
    );
    final file = File(local.coverFile.path);
    await file.parent.create(recursive: true);
    await file.writeAsBytes(await cache.page.readAsBytes());
    await LocalManager().add(local);
  });

  tearDownAll(() async {
    ImageDownloader.cancelAllLoadingImages();
    ComicSourceManager().remove(sourceKey);
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    CacheManager.instance = null;
    Log.isMuted = false;
    debugDefaultTargetPlatformOverride = null;
    final parent = Directory.systemTemp.absolute.path;
    if (!temp.absolute.path.startsWith('$parent${Platform.pathSeparator}')) {
      throw StateError('Test directory must remain inside system temp');
    }
    await temp.delete(recursive: true);
  });

  test(
    'relative covers load local bytes from history, details and generic images',
    () async {
      final cache = CacheManager.instance as _PageCache;
      final bytes = await cache.page.readAsBytes();
      final events = StreamController<ImageChunkEvent>.broadcast();
      addTearDown(events.close);
      for (final cover in ['cover.png', '.redownload-123/cover.png']) {
        final local = LocalComic(
          id: 'local-cover',
          title: 'Local cover',
          subtitle: '',
          tags: const [],
          directory: temp.uri.resolve('cover-book/').toFilePath(),
          chapters: null,
          cover: cover,
          comicType: ComicType(source.intKey),
          downloadedChapters: const [],
          createdAt: DateTime(2026),
        );
        final file = File(local.coverFile.path);
        await file.parent.create(recursive: true);
        await file.writeAsBytes(bytes);
        await LocalManager().add(local);
        final history = History.fromMap({
          'id': local.id,
          'title': local.title,
          'type': source.intKey,
          'cover': cover,
        });
        for (final provider in <BaseImageProvider>[
          HistoryImageProvider(history),
          CachedImageProvider(cover, sourceKey: sourceKey, cid: local.id),
          comicDetailCoverProvider(
                sourceKey: sourceKey,
                id: local.id,
                cover: cover,
                localComic: local,
              )
              as BaseImageProvider,
        ]) {
          expect(await provider.load(events, () {}), orderedEquals(bytes));
        }
        expect(
          cache.calls,
          isEmpty,
          reason: 'Local covers must not reach the network loader',
        );
        expect(await file.readAsBytes(), orderedEquals(bytes));
      }
    },
  );

  test(
    'remote URLs and source-defined keys retain their thumbnail route',
    () async {
      final cache = CacheManager.instance as _PageCache;
      final events = StreamController<ImageChunkEvent>.broadcast();
      addTearDown(events.close);
      for (final url in [
        'https://example.invalid/cover.png',
        '//example.invalid/cover.png',
        '/source/cover-key',
        'source:cover',
        'opaque/cover-key',
      ]) {
        cache.thumbnails[ImageDownloader.thumbnailCacheKey(
              url,
              sourceKey,
              'local-cover',
            )] =
            cache.page;
        for (final provider in <BaseImageProvider>[
          CachedImageProvider(url, sourceKey: sourceKey, cid: 'local-cover'),
          HistoryImageProvider(
            History.fromMap({
              'id': 'local-cover',
              'type': source.intKey,
              'cover': url,
            }),
          ),
        ]) {
          cache.calls.clear();
          expect(
            await provider.load(events, () {}),
            orderedEquals(await cache.page.readAsBytes()),
          );
          expect(cache.calls, [
            ImageDownloader.thumbnailCacheKey(url, sourceKey, 'local-cover'),
          ]);
        }
      }
    },
  );

  test('a missing cover keeps the local image scan fallback', () async {
    final cache = CacheManager.instance as _PageCache;
    cache.calls.clear();
    final local = LocalComic(
      id: 'missing-cover',
      title: 'Missing cover',
      subtitle: '',
      tags: const [],
      directory: temp.uri.resolve('missing-cover-book/').toFilePath(),
      chapters: null,
      cover: '.redownload-999/cover.png',
      comicType: ComicType(source.intKey),
      downloadedChapters: const [],
      createdAt: DateTime(2026),
    );
    final page = File('${local.baseDir}/page.png');
    await page.parent.create(recursive: true);
    await page.writeAsBytes(await cache.page.readAsBytes());
    await LocalManager().add(local);
    final events = StreamController<ImageChunkEvent>.broadcast();
    addTearDown(events.close);
    for (final provider in <BaseImageProvider>[
      HistoryImageProvider(
        History.fromMap({
          'id': local.id,
          'title': local.title,
          'type': source.intKey,
          'cover': local.cover,
        }),
      ),
      CachedImageProvider(local.cover, sourceKey: sourceKey, cid: local.id),
    ]) {
      expect(
        await provider.load(events, () {}),
        orderedEquals(await page.readAsBytes()),
      );
    }
    expect(cache.calls, isEmpty);
  });

  for (final oldCover in [
    '.redownload-1/cover.png',
    r'.redownload-1\cover.png',
  ]) {
    test(
      'old repair cover $oldCover works after the source is removed',
      () async {
        final cache = CacheManager.instance as _PageCache;
        cache.calls.clear();
        final local = LocalManager().find(
          'local-cover',
          ComicType(source.intKey),
        )!;
        final history = History.fromMap({
          'id': local.id,
          'type': source.intKey,
          'cover': oldCover,
        });
        ComicSourceManager().remove(sourceKey);
        try {
          final events = StreamController<ImageChunkEvent>.broadcast();
          addTearDown(events.close);
          for (final provider in <BaseImageProvider>[
            HistoryImageProvider(history),
            CachedImageProvider(
              history.cover,
              sourceKey: sourceKey,
              cid: local.id,
            ),
            comicDetailCoverProvider(
                  sourceKey: sourceKey,
                  id: local.id,
                  cover: history.cover,
                  localComic: local,
                )
                as BaseImageProvider,
          ]) {
            expect(
              await provider.load(events, () {}),
              orderedEquals(await local.coverFile.readAsBytes()),
            );
          }
          expect(cache.calls, isEmpty);
        } finally {
          ComicSourceManager().add(source);
        }
      },
    );
  }

  test(
    'file covers and cancelled loads keep their original behavior',
    () async {
      final local = LocalManager().find(
        'local-cover',
        ComicType(source.intKey),
      )!;
      final events = StreamController<ImageChunkEvent>.broadcast();
      addTearDown(events.close);
      expect(
        await CachedImageProvider(
          'file://${local.coverFile.path}',
        ).load(events, () {}),
        orderedEquals(await local.coverFile.readAsBytes()),
      );
      final provider = CachedImageProvider(
        local.cover,
        sourceKey: sourceKey,
        cid: local.id,
      );
      await expectLater(
        provider.load(events, () => throw StateError('cancelled')),
        throwsStateError,
      );
      expect(CachedImageProvider.loadingCount, 0);
    },
  );

  test(
    'thumbnail loading does not require local manager initialization',
    () async {
      final cache = CacheManager.instance as _PageCache;
      const url = 'cover.png';
      final key = ImageDownloader.thumbnailCacheKey(
        url,
        sourceKey,
        'unregistered',
      );
      cache.thumbnails[key] = cache.page;
      cache.calls.clear();
      final events = StreamController<ImageChunkEvent>.broadcast();
      addTearDown(events.close);
      LocalManager().isInitialized = false;
      try {
        expect(
          await CachedImageProvider(
            url,
            sourceKey: sourceKey,
            cid: 'unregistered',
          ).load(events, () {}),
          orderedEquals(await cache.page.readAsBytes()),
        );
        expect(cache.calls, [key]);
      } finally {
        LocalManager().isInitialized = true;
      }
    },
  );

  test(
    'an unavailable legacy cover retains the source refresh fallback',
    () async {
      final cache = CacheManager.instance as _PageCache;
      final local = LocalComic(
        id: 'gone-directory',
        title: 'Gone directory',
        subtitle: '',
        tags: const [],
        directory: '${temp.path}/never-created',
        chapters: null,
        cover: 'cover.png',
        comicType: ComicType(source.intKey),
        downloadedChapters: const [],
        createdAt: DateTime(2026),
      );
      await LocalManager().add(local);
      final key = ImageDownloader.thumbnailCacheKey(
        local.cover,
        sourceKey,
        local.id,
      );
      cache.misses.add(key);
      final refreshedKey = ImageDownloader.thumbnailCacheKey(
        'https://example.invalid/refreshed.png',
        sourceKey,
      );
      cache.thumbnails[refreshedKey] = cache.page;
      cache.calls.clear();
      detailsRequests = 0;
      final events = StreamController<ImageChunkEvent>.broadcast();
      addTearDown(events.close);
      expect(
        await CachedImageProvider(
          local.cover,
          sourceKey: sourceKey,
          cid: local.id,
        ).load(events, () {}),
        orderedEquals(await cache.page.readAsBytes()),
      );
      expect(detailsRequests, 1);
      expect(cache.calls, [key, refreshedKey]);
      expect(CachedImageProvider.loadingCount, 0);
    },
  );
}
