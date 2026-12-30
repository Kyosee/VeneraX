import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/window_frame.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_models.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/foundation/tap_grid.dart';
import 'package:venera/network/images.dart';
import 'package:venera/network/download.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart' show overrideIO;

import 'fixtures/download_png.dart';

class _CachedPage implements File {
  _CachedPage(this.bytes);

  final Uint8List bytes;

  @override
  String get path => 'reader-actions-test.png';

  @override
  Future<Uint8List> readAsBytes() async => bytes;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _PageCache implements CacheManager {
  _PageCache(this.pages);

  final Map<String, File> pages;
  final requests = <String>[];

  @override
  Future<File?> findCache(String key, [int duration = 604800000]) async {
    requests.add(key);
    return pages[key];
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const memoryChannel = MethodChannel('flutter_memory_info');
  const windowChannel = MethodChannel('window_manager');
  const sourceKey = 'reader_image_actions_test';
  const comicId = 'image-actions';
  const favoriteFolder = 'Reader menu favorites';
  const chapters = ComicChapters({
    'first': 'First chapter',
    'second': 'Second chapter',
  });
  final chapterImages = {
    for (final chapter in ['first', 'second'])
      chapter: [
        for (var page = 1; page <= 4; page++)
          'https://reader.invalid/$chapter/$page.png',
      ],
  };
  final chapterRequests = <String?>[];
  String? failedChapter;
  String? chapterFailure;
  late Directory temp;
  late ComicSource source;
  late _PageCache cache;
  late ui.Image pixels;
  late Uint8List imageBytes;

  setUpAll(() async {
    Log.isMuted = true;
    temp = Directory.systemTemp.createTempSync('reader-image-actions-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await appdata.init();
    await AppTranslation.init();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await JsEngine().init();
      await ComicSourceManager().init();
      await LocalManager().init();
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
    await HistoryManager().init();
    ImageFavoriteManager().init();
    await LocalFavoritesManager().init();
    LocalFavoritesManager().createFolder(favoriteFolder);
    source = ComicSource(
      'Image actions test',
      sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (id) async => Res(
        ComicDetails.fromJson({
          'title': 'Image actions test',
          'cover': 'https://reader.invalid/cover.png',
          'comicId': id,
          'sourceKey': sourceKey,
          'tags': <String, List<String>>{},
          'chapters': chapters.toJson(),
        }),
      ),
      null,
      (id, chapter) async {
        chapterRequests.add(chapter);
        if (chapter == failedChapter) {
          return chapterFailure == 'empty'
              ? const Res(<String>[])
              : const Res.error('Invalid Status Code: 500');
        }
        return Res(List<String>.of(chapterImages[chapter]!));
      },
      (image, cid, eid) async {
        throw const HttpException('Network is disabled in this test');
      },
      null,
      '',
      '',
      '1.0.0',
      null,
      null,
      (comic, ep, page, reply) async => const Res(<Comment>[], subData: 1),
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
    pixels = await picture.toImage(300, 450);
    imageBytes = (await pixels.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    picture.dispose();
    cache = _PageCache({
      ImageDownloader.thumbnailCacheKey(
        'https://reader.invalid/cover.png',
        sourceKey,
      ): _CachedPage(
        imageBytes,
      ),
      for (final chapter in chapterImages.entries)
        for (final image in chapter.value)
          ImageDownloader.imageCacheKey(image, sourceKey, comicId, chapter.key):
              _CachedPage(imageBytes),
    });
    CacheManager.instance = cache;
  });

  setUp(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      (call) async => false,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      (call) async =>
          call.method == 'getFreePhysicalMemorySize' ? 4 << 30 : null,
    );
    cache.requests.clear();
    chapterRequests.clear();
    final favorite = ImageFavoriteManager().find(comicId, sourceKey);
    if (favorite != null) {
      ImageFavoriteManager().deleteImageFavorite(favorite.images.toList());
    }
    LocalFavoritesManager().deleteComicWithId(
      favoriteFolder,
      comicId,
      ComicType(source.intKey),
    );
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      windowChannel,
      null,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      null,
    );
    App.mainNavigatorKey = null;
  });

  tearDownAll(() async {
    ImageDownloader.cancelAllLoadingImages();
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    ComicSourceManager().remove(sourceKey);
    JsEngine().dispose();
    CacheManager.instance = null;
    pixels.dispose();
    Log.isMuted = false;
    debugDefaultTargetPlatformOverride = null;
    final parent = Directory.systemTemp.absolute.path;
    if (!temp.absolute.path.startsWith('$parent${Platform.pathSeparator}')) {
      throw StateError('Test directory must remain inside system temp');
    }
    await temp.delete(recursive: true);
  });

  Future<void> pumpIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }

  Future<void> drain(WidgetTester tester, Future<void> Function() work) async {
    var done = false;
    Object? failure;
    StackTrace? failureStack;
    // Shared database queues must not retain a completed test's fake zone.
    await tester.runAsync(() async {
      unawaited(
        work().then(
          (_) => done = true,
          onError: (Object error, StackTrace stack) {
            failure = error;
            failureStack = stack;
            done = true;
          },
        ),
      );
    });
    for (var i = 0; i < 500 && !done; i++) {
      await pumpIo(tester);
    }
    if (failure != null) Error.throwWithStackTrace(failure!, failureStack!);
    expect(done, isTrue, reason: 'Reader writes must settle before teardown');
  }

  Future<({dynamic reader, dynamic view, History history})> openReader(
    WidgetTester tester, {
    ReaderMode mode = ReaderMode.galleryLeftToRight,
    int initialPage = 1,
    int initialChapter = 1,
    int perScreen = 1,
    bool seamless = false,
    bool showComments = false,
    String longPressAction = 'menu',
    String quickCollectImage = 'No',
    bool expectLoadError = false,
    ComicType? comicType,
  }) async {
    for (final entry in <String, dynamic>{
      'language': 'en-US',
      'readerMode': mode.key,
      'adaptiveReading': false,
      'readerScreenPicNumberForLandscape': perScreen,
      'readerScreenPicNumberForPortrait': perScreen,
      'showSingleImageOnFirstPage': false,
      'splitWidePages': 'off',
      'showChapterComments': showComments,
      'enableContinuousChapterReading': seamless,
      'enableClockAndBatteryInfoInReader': false,
      'enableTurnPageByVolumeKey': false,
      'autoRemoveFromReadLater': false,
      'autoFullscreenOnRead': false,
      'enablePageAnimation': false,
      'enableDoubleTapToZoom': true,
      'enableTapToTurnPages': false,
      TapGridProfile.settingKey: '',
      'limitImageWidth': false,
      'readerCenterPageOnTurn': false,
      'readerPageSpacing': 0.0,
      'preloadImageCount': 0,
      'quickCollectImage': quickCollectImage,
      'autoFavoriteCover': false,
      'localFavoritesFirst': true,
      'autoCloseFavoritePanel': false,
      'longPressAction': longPressAction,
      'galleryFillScreen': false,
    }.entries) {
      appdata.settings[entry.key] = entry.value;
    }
    for (final chapter in chapterImages.entries) {
      for (var i = 0; i < chapter.value.length; i++) {
        for (final resize in [false, true]) {
          PaintingBinding.instance.imageCache.putIfAbsent(
            ReaderImageProvider(
              chapter.value[i],
              sourceKey,
              comicId,
              chapter.key,
              i + 1,
              enableResize: resize,
            ),
            () => OneFrameImageStreamCompleter(
              SynchronousFuture(ImageInfo(image: pixels.clone())),
            ),
          );
        }
      }
    }
    final history = History.fromMap({
      'id': comicId,
      'type': comicType?.value ?? source.intKey,
      'title': 'Image actions test',
      'ep': initialChapter,
      'page': initialPage,
    });
    App.mainNavigatorKey = App.rootNavigatorKey;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        navigatorObservers: [App.rootRouteObserver],
        builder: (context, child) => WindowFrame(OverlayWidget(child!)),
        home: Scaffold(
          body: Reader(
            type: comicType ?? ComicType(source.intKey),
            cid: comicId,
            name: 'Image actions test',
            chapters: chapters,
            history: history,
            initialChapter: initialChapter,
            initialPage: initialPage,
            author: '',
            tags: const [],
          ),
        ),
      ),
    );
    final dynamic reader = tester.state(find.byType(Reader));
    for (var i = 0; i < 50; i++) {
      await pumpIo(tester);
      if (!reader.isLoading &&
          find.byType(ComicImage).evaluate().isNotEmpty &&
          PaintingBinding.instance.imageCache.pendingImageCount == 0) {
        break;
      }
    }
    await tester.pumpAndSettle();
    final dynamic view = expectLoadError
        ? null
        : tester.state(
            find.byWidgetPredicate(
              (widget) =>
                  widget.runtimeType.toString() ==
                  (mode.isGallery ? '_GalleryMode' : '_ContinuousMode'),
            ),
          );
    expect(reader.isLoading, isFalse);
    expect(tester.takeException(), isNull);
    return (reader: reader, view: view, history: history);
  }

  Future<void> closeReader(WidgetTester tester, History history) async {
    await tester.pumpWidget(const SizedBox.shrink());
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    await drain(tester, () => HistoryManager().addHistoryAsync(history));
    await tester.pump(const Duration(minutes: 2));
    await drain(
      tester,
      () => DatabaseGateway.instance.runExclusive(() async {}),
    );
    if (App.isDesktop) await drain(tester, () => WindowFullscreen.set(false));
  }

  for (final pureLocal in [false, true]) {
    testWidgets(
      'missing local chapter recovery and dedup (imported: $pureLocal)',
      (tester) async {
        tester.view.physicalSize = const Size(360, 640);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        final type = pureLocal ? ComicType.local : ComicType(source.intKey);
        await drain(
          tester,
          () => LocalManager().add(
            LocalComic(
              id: comicId,
              title: 'Image actions test',
              subtitle: '',
              tags: const [],
              directory: '${temp.path}/missing-reader-$pureLocal',
              chapters: chapters,
              cover: 'cover.png',
              comicType: type,
              downloadedChapters: const ['first', 'second'],
              createdAt: DateTime.utc(2026),
            ),
          ),
        );
        LocalManager().setNetworkBlocked(true);
        final opened = await openReader(
          tester,
          expectLoadError: true,
          comicType: type,
          initialPage: 3,
        );
        try {
          final action = find.text('Download this chapter again');
          expect(action, pureLocal ? findsNothing : findsOneWidget);
          expect(find.textContaining('PathNotFoundException'), findsNothing);
          if (!pureLocal) {
            await tester.tap(action);
            for (
              var i = 0;
              i < 100 && LocalManager().downloadingTasks.isEmpty;
              i++
            ) {
              await pumpIo(tester);
            }
            final tasks = LocalManager().downloadingTasks;
            expect(tasks, hasLength(1));
            final queued = tasks.single as ImagesDownloadTask;
            expect(queued.redownload, isTrue);
            expect(queued.chapters, ['first']);
            await tester.tap(action);
            await tester.pumpAndSettle();
            expect(tasks, hasLength(1));
            expect(opened.reader.page, 3);
          }
          expect(tester.takeException(), isNull);
        } finally {
          LocalManager().cancelAll();
          LocalManager().setNetworkBlocked(false);
          LocalManager().remove(comicId, type);
          await drain(tester, LocalManager().saveCurrentDownloadingTasks);
          final saved = File('${temp.path}/downloading_tasks.json');
          bool savedEmptyQueue() =>
              saved.existsSync() &&
              saved.readAsStringSync() == '[]' &&
              !File('${saved.path}.tmp').existsSync();
          for (var i = 0; i < 100 && !savedEmptyQueue(); i++) {
            await pumpIo(tester);
          }
          expect(savedEmptyQueue(), isTrue);
          await closeReader(tester, opened.history);
        }
      },
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'repair refreshes the reader and keeps its page and favorite',
    (tester) => overrideIO(() async {
      tester.view.physicalSize = const Size(360, 640);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final type = ComicType(source.intKey);
      final directory = '${temp.path}/reader-success';
      await tester.runAsync(() async {
        await Directory('$directory/second').create(recursive: true);
        await File('$directory/second/0.png').writeAsBytes(imageBytes);
      });
      await drain(
        tester,
        () => LocalManager().add(
          LocalComic(
            id: comicId,
            title: 'Image actions test',
            subtitle: '',
            tags: const [],
            directory: directory,
            chapters: chapters,
            cover: 'cover.png',
            comicType: type,
            downloadedChapters: const ['first', 'second'],
            createdAt: DateTime.utc(2026),
          ),
        ),
      );
      LocalFavoritesManager().addComic(
        favoriteFolder,
        FavoriteItem(
          id: comicId,
          name: 'Image actions test',
          author: '',
          coverPath: '',
          type: type,
          tags: const [],
        ),
      );
      final opened = await openReader(
        tester,
        expectLoadError: true,
        initialPage: 3,
      );
      try {
        await tester.tap(find.text('Download this chapter again'));
        for (var i = 0; i < 500; i++) {
          await pumpIo(tester);
          if (opened.reader.images != null &&
              !opened.reader.isLoading &&
              LocalManager().downloadingTasks.isEmpty &&
              find.byType(ComicImage).evaluate().isNotEmpty &&
              PaintingBinding.instance.imageCache.pendingImageCount == 0) {
            break;
          }
        }
        await tester.pumpAndSettle();
        expect(LocalManager().downloadingTasks, isEmpty);
        expect(find.text('Download this chapter again'), findsNothing);
        expect(opened.reader.page, 3);
        expect(opened.reader.images, hasLength(4));
        expect(
          (opened.reader.images as List).every(
            (image) => image.toString().contains('.redownload-'),
          ),
          isTrue,
        );
        expect(
          LocalFavoritesManager().find(comicId, type),
          contains(favoriteFolder),
        );
        expect(
          await tester.runAsync(
            () => File('$directory/second/0.png').readAsBytes(),
          ),
          imageBytes,
        );
        await drain(
          tester,
          () => HistoryManager().addHistoryAsync(opened.history),
        );
        expect(HistoryManager().find(comicId, type)!.page, 3);
        expect(tester.takeException(), isNull);
      } finally {
        LocalManager().cancelAll();
        await drain(tester, LocalManager().saveCurrentDownloadingTasks);
        for (var i = 0; i < 20; i++) {
          await pumpIo(tester);
        }
        LocalManager().remove(comicId, type);
        await closeReader(tester, opened.history);
      }
    }),
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets('continuous recovery targets the failed next chapter', (tester) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final type = ComicType(source.intKey);
    await drain(tester, () => LocalManager().add(LocalComic(
      id: comicId, title: 'Image actions test', subtitle: '', tags: const [],
      directory: '${temp.path}/missing-next-chapter', chapters: chapters,
      cover: 'cover.png', comicType: type, downloadedChapters: const ['second'],
      createdAt: DateTime.utc(2026),
    )));
    LocalManager().setNetworkBlocked(true);
    final opened = await openReader(tester, mode: ReaderMode.continuousTopToBottom, seamless: true, initialPage: 4);
    try {
      final action = find.text('Download this chapter again');
      for (var i = 0; i < 50 && action.evaluate().isEmpty; i++) { await pumpIo(tester); }
      expect(action, findsOneWidget);
      expect(opened.reader.chapter, 1);
      await tester.ensureVisible(action);
      await tester.pumpAndSettle();
      await tester.tap(action);
      for (var i = 0; i < 50 && LocalManager().downloadingTasks.isEmpty; i++) { await pumpIo(tester); }
      final task = LocalManager().downloadingTasks.single as ImagesDownloadTask;
      expect(task.redownload, isTrue);
      expect(task.chapters, ['second']);
      expect(tester.takeException(), isNull);
    } finally {
      LocalManager().cancelAll();
      LocalManager().setNetworkBlocked(false);
      await drain(tester, LocalManager().saveCurrentDownloadingTasks);
      final saved = File('${temp.path}/downloading_tasks.json');
      for (var i = 0; i < 100; i++) {
        await pumpIo(tester);
        if (saved.existsSync() && saved.readAsStringSync() == '[]' &&
            !File('${saved.path}.tmp').existsSync()) {
          break;
        }
      }
      LocalManager().remove(comicId, type);
      await closeReader(tester, opened.history);
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  Finder imageFinder(String chapter, int page) => find.byWidgetPredicate(
    (widget) =>
        widget is ComicImage &&
        widget.image is ReaderImageProvider &&
        (widget.image as ReaderImageProvider).eid == chapter &&
        (widget.image as ReaderImageProvider).page == page,
    skipOffstage: false,
  );

  for (final comments in [false, true]) {
    for (final failure in ['empty', '500']) {
      testWidgets(
        'continuous chapter $failure can retry (comments: $comments)',
        (tester) async {
          tester.view.physicalSize = const Size(430, 900);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.reset);
          failedChapter = 'second';
          chapterFailure = failure;
          final opened = await openReader(
            tester,
            mode: ReaderMode.continuousTopToBottom,
            seamless: true,
            showComments: comments,
            initialPage: 4,
          );
          try {
            final message = failure == 'empty'
                ? 'No images were returned for this chapter'
                : 'The service is temporarily unable to process the request. Please try again later.';
            expect(find.text(message), findsOneWidget);
            expect(opened.reader.chapter, 1);
            expect(opened.reader.page, 4);
            expect(chapterRequests.where((c) => c == 'second'), hasLength(1));
            await tester.pumpAndSettle();
            expect(
              chapterRequests.where((c) => c == 'second'),
              hasLength(1),
              reason: 'Failed preloads must wait for an explicit retry',
            );
            failedChapter = null;
            final retry = find.text('Tap to retry');
            await tester.ensureVisible(retry);
            await tester.pumpAndSettle();
            await tester.tap(retry);
            for (var i = 0; i < 50; i++) {
              await pumpIo(tester);
            }
            await tester.pumpAndSettle();
            expect(chapterRequests.where((c) => c == 'second'), hasLength(2));
            expect(find.text(message), findsNothing);
            expect(imageFinder('second', 1), findsWidgets);
            expect(tester.takeException(), isNull);
          } finally {
            failedChapter = null;
            chapterFailure = null;
            await closeReader(tester, opened.history);
          }
        },
        variant: TargetPlatformVariant.only(TargetPlatform.android),
      );
    }
  }

  for (final failure in ['empty', '500']) {
    testWidgets('automatic page turns stop at a failed $failure chapter', (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      failedChapter = 'second';
      chapterFailure = failure;
      appdata.settings['autoPageTurningMode'] = 'page';
      appdata.settings['autoPageTurningInterval'] = 1;
      final opened = await openReader(tester, mode: ReaderMode.continuousTopToBottom,
          seamless: true, initialPage: 4);
      try {
        expect(chapterRequests.where((c) => c == 'second'), hasLength(1));
        opened.reader.toggleAutoPageTurning();
        for (var i = 0; i < 12 && opened.reader.autoPageTurning; i++) {
          await tester.pump(const Duration(seconds: 2));
          await pumpIo(tester);
        }
        expect(opened.reader.autoPageTurning, isFalse);
        await tester.pump(const Duration(seconds: 10));
        expect(chapterRequests.where((c) => c == 'second'), hasLength(1));
        expect(opened.reader.chapter, 1);
        expect(tester.takeException(), isNull);
      } finally {
        failedChapter = null;
        chapterFailure = null;
        await closeReader(tester, opened.history);
      }
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  testWidgets(
    'empty previous chapter can be retried without skipping it',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      failedChapter = 'first';
      chapterFailure = 'empty';
      final opened = await openReader(
        tester,
        mode: ReaderMode.continuousTopToBottom,
        seamless: true,
        initialChapter: 2,
      );
      try {
        expect(chapterRequests.where((c) => c == 'first'), hasLength(1));
        await tester.drag(find.byType(Reader), const Offset(0, 650));
        await tester.pumpAndSettle();
        expect(
          find.text('No images were returned for this chapter'),
          findsOneWidget,
        );
        expect(opened.reader.chapter, 2);
        expect(opened.reader.page, 1);
        failedChapter = null;
        final retry = find.text('Tap to retry');
        await tester.ensureVisible(retry);
        await tester.pumpAndSettle();
        await tester.tap(retry);
        for (var i = 0; i < 50; i++) {
          await pumpIo(tester);
        }
        await tester.pumpAndSettle();
        expect(chapterRequests.where((c) => c == 'first'), hasLength(2));
        expect(
          find.text('No images were returned for this chapter'),
          findsNothing,
        );
        expect(imageFinder('first', 4), findsWidgets);
        expect(tester.takeException(), isNull);
      } finally {
        failedChapter = null;
        chapterFailure = null;
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  Rect imageRect(WidgetTester tester, String chapter, int page) {
    final element = imageFinder(chapter, page).evaluate().single;
    final box = element.renderObject! as RenderBox;
    return MatrixUtils.transformRect(
      box.getTransformTo(null),
      Offset.zero & box.size,
    );
  }

  Offset imagePoint(WidgetTester tester, String chapter, int page) {
    final visible = imageRect(
      tester,
      chapter,
      page,
    ).intersect(tester.getRect(find.byType(Reader)));
    expect(visible.width, greaterThan(5));
    expect(visible.height, greaterThan(5));
    return visible.center;
  }

  Future<void> longPress(WidgetTester tester, Offset point) async {
    final gesture = await tester.startGesture(point);
    await tester.pump(const Duration(milliseconds: 750));
    await gesture.up();
    await tester.pumpAndSettle();
  }

  Future<void> openImageMenu(WidgetTester tester, Offset point) async {
    if (!App.isDesktop) return longPress(tester, point);
    final mouse = await tester.startGesture(
      point,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await mouse.up();
    await tester.pumpAndSettle();
  }

  Future<void> doubleTap(WidgetTester tester, Offset point) async {
    await tester.tapAt(point);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tapAt(point);
    await tester.pumpAndSettle();
  }

  void expectActions({required bool desktop}) {
    expect(find.text('Collect the image'), findsOneWidget);
    expect(find.text('Save Image'), findsOneWidget);
    expect(find.text('Set as cover'), findsOneWidget);
    expect(find.text('Favorite comic'), findsOneWidget);
    expect(find.text('Download chapter'), findsOneWidget);
    expect(find.text('Copy Image'), desktop ? findsOneWidget : findsNothing);
  }

  Future<void> tapSetAsCover(WidgetTester tester, String expected) async {
    await tester.tap(find.text('Set as cover'));
    final message = find.text(expected);
    for (var i = 0; i < 100 && message.evaluate().isEmpty; i++) {
      await pumpIo(tester);
    }
    expect(message, findsOneWidget);
    await tester.pumpAndSettle();
  }

  Future<void> expectCoverFrom(
    WidgetTester tester,
    String chapter,
    int page,
  ) async {
    final key = ImageDownloader.imageCacheKey(
      chapterImages[chapter]![page - 1],
      sourceKey,
      comicId,
      chapter,
    );
    // Only the targeted original differs from the rendered pages.
    final original = cache.pages[key]!;
    final bytes = downloadPng();
    cache.pages[key] = _CachedPage(bytes);
    try {
      await tapSetAsCover(tester, 'Cover updated');
      final ref = ComicCoverStore.reference(sourceKey, comicId);
      expect(ComicCoverStore.fileFor(ref)!.readAsBytesSync(), bytes);
    } finally {
      cache.pages[key] = original;
      await drain(tester, () => ComicCoverStore.reset(sourceKey, comicId));
      await tester.pump(const Duration(seconds: 3));
    }
  }

  void expectCollected(String chapter, int page, int ep) {
    final favorite = ImageFavoriteManager().find(comicId, sourceKey)!;
    expect(favorite.images, hasLength(1));
    expect(favorite.images.single.eid, chapter);
    expect(favorite.images.single.ep, ep);
    expect(favorite.images.single.page, page);
    expect(favorite.images.single.imageKey, chapterImages[chapter]![page - 1]);
  }

  testWidgets(
    'single-page translation menus work in original and translated views',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      appdata.settings['imageTranslationSource'] = 'en';
      appdata.settings['imageTranslationProviders'] = [
        {'id': 'test', 'kind': LlmProviderKind.publicFree.token},
      ];
      // Only readiness is simulated; cached pages keep OCR and network idle.
      for (final component in [
        TranslationModels.activeDetector,
        TranslationModels.ocrEn,
      ]) {
        Directory(component.directory).createSync(recursive: true);
        for (final spec in component.files) {
          final file = File(
            component.filePath(spec.name),
          ).openSync(mode: FileMode.write);
          try {
            file.truncateSync(spec.size ?? 1);
          } finally {
            file.closeSync();
          }
        }
        if (component.marker) {
          File(component.filePath(ModelComponent.markerName)).createSync();
        }
      }
      TranslationModels.invalidateReadyCache();
      ImageTranslationService.setEnabledForComic(comicId, sourceKey, true);
      addTearDown(() {
        ImageTranslationService.setEnabledForComic(comicId, sourceKey, false);
        appdata.settings['imageTranslationProviders'] = <dynamic>[];
        TranslationModels.invalidateReadyCache();
      });
      expect(ImageTranslationService.enabledFor(comicId, sourceKey), isTrue);
      for (final chapter in chapterImages.entries) {
        for (var i = 0; i < chapter.value.length; i++) {
          final key = ImageTranslationService.cacheKeyFor(
            sourceKey,
            comicId,
            chapter.key,
            i + 1,
          );
          cache.pages[ImageTranslationService.renderedKey(
            key,
            TranslationConfig.of(comicId, sourceKey).mode,
          )] = _CachedPage(
            imageBytes,
          );
        }
      }

      for (final (mode, perScreen) in [
        (ReaderMode.galleryLeftToRight, 1),
        (ReaderMode.galleryLeftToRight, 2),
        (ReaderMode.continuousTopToBottom, 1),
      ]) {
        tester.view.physicalSize = perScreen == 2
            ? const Size(900, 600)
            : const Size(390, 844);
        final opened = await openReader(
          tester,
          mode: mode,
          perScreen: perScreen,
        );
        final dynamic scaffold = tester.state(
          find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_ReaderScaffold',
          ),
        );
        Future<void> openChrome() async {
          if (!scaffold.isOpen) scaffold.openOrClose();
          await tester.pumpAndSettle();
        }

        Future<void> checkConfirmation() async {
          await tester.tap(find.text('Re-translate this page'));
          await tester.pumpAndSettle();
          if (perScreen == 2) {
            await tester.tapAt(imagePoint(tester, 'first', 2));
            await tester.pumpAndSettle();
          }
          expect(
            find.text(
              'Translate page $perScreen again? A paid service may charge for this request.',
            ),
            findsOneWidget,
          );
          await tester.binding.handlePopRoute();
          await tester.pumpAndSettle();
          expect(opened.reader.page, 1);
          expect(tester.takeException(), isNull);
        }

        try {
          for (final original in [false, true]) {
            await openChrome();
            if (original) {
              await tester.tap(find.byIcon(Icons.image_outlined));
              for (var i = 0; i < 10; i++) {
                await pumpIo(tester);
              }
              await tester.pumpAndSettle();
            }
            expect(opened.reader.showOriginalPages, original);
            final toggle = find.byIcon(
              original ? Icons.translate : Icons.image_outlined,
            );
            await tester.longPress(toggle);
            await tester.pumpAndSettle();
            expect(find.text('Re-translate this page'), findsOneWidget);
            expect(opened.reader.showOriginalPages, original);
            await checkConfirmation();
            expect(opened.reader.showOriginalPages, original);

            await openChrome();
            await tester.tap(find.byType(MenuButton));
            await tester.pumpAndSettle();
            expect(find.text('Re-translate this page'), findsOneWidget);
            await checkConfirmation();
            expect(opened.reader.showOriginalPages, original);
          }
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
      TargetPlatform.windows,
    }),
  );

  final mobilePlatforms = TargetPlatformVariant({
    TargetPlatform.android,
    TargetPlatform.iOS,
  });

  testWidgets(
    'image menu haptics fire once when ready and can be disabled',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      final impacts = <Object?>[];
      final messenger = binding.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          impacts.add(call.arguments);
          throw PlatformException(code: 'unavailable');
        }
        return null;
      });
      try {
        final point = imagePoint(tester, 'first', 1);
        final drift = await tester.startGesture(point);
        await drift.moveBy(const Offset(11, 0));
        await drift.moveTo(point);
        await tester.pump(const Duration(milliseconds: 750));
        await drift.up();
        expect(impacts, isEmpty);

        final finger = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 699));
        expect(impacts, isEmpty);
        await tester.pump(const Duration(milliseconds: 1));
        expect(impacts, ['HapticFeedbackType.lightImpact']);
        await tester.pump(const Duration(seconds: 1));
        expect(find.text('Save Image'), findsNothing);
        await finger.up();
        await tester.pumpAndSettle();
        expectActions(desktop: false);
        await tester.tapAt(const Offset(20, 20));
        await tester.pumpAndSettle();
        expect(find.text('Save Image'), findsNothing);

        appdata.settings['imageMenuHaptics'] = false;
        await longPress(tester, point);
        expectActions(desktop: false);
        expect(impacts, ['HapticFeedbackType.lightImpact']);
        expect(tester.takeException(), isNull);
      } finally {
        messenger.setMockMethodCallHandler(SystemChannels.platform, null);
        appdata.settings['imageMenuHaptics'] = true;
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'image menu waits for release and does not also turn the page',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        appdata.settings['enableTapToTurnPages'] = true;
        final point = imagePoint(tester, 'first', 1) + const Offset(115, 0);
        final finger = await tester.startGesture(point);
        await finger.moveBy(const Offset(-6, 8));
        await tester.pump(const Duration(milliseconds: 699));
        expect(find.text('Save Image'), findsNothing);
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pump();
        expect(find.text('Save Image'), findsNothing);
        await finger.up();
        await tester.pumpAndSettle();
        expectActions(desktop: false);
        expect(opened.reader.page, 1);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'shorter holds turn pages and a changed image cancels a ready menu',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        appdata.settings['enableTapToTurnPages'] = true;
        final point = imagePoint(tester, 'first', 1) + const Offset(115, 0);
        final tap = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 600));
        await tap.up();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(opened.reader.page, 2);
        expect(find.text('Save Image'), findsNothing);

        final held = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 750));
        opened.reader.toNextPage();
        await tester.pumpAndSettle();
        expect(opened.reader.page, 3);
        await held.up();
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(find.text('Save Image'), findsNothing);
        expect(opened.reader.page, 3);

        await tester.tapAt(point);
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();
        expect(opened.reader.page, 4);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'slow page swipes before and after the long press delay stay in the reader',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        for (final page in [1, 2]) {
          final point =
              imagePoint(tester, 'first', page) + const Offset(115, 0);
          final finger = await tester.startGesture(point);
          if (page == 1) {
            for (var step = 0; step < 6; step++) {
              await tester.pump(const Duration(milliseconds: 80));
              await finger.moveBy(const Offset(-2, 0));
            }
          }
          await tester.pump(const Duration(milliseconds: 750));
          for (var step = 0; step < 14; step++) {
            await finger.moveBy(const Offset(-20, 0));
            await tester.pump(const Duration(milliseconds: 16));
          }
          await finger.up();
          await tester.pumpAndSettle();
          expect(find.text('Save Image'), findsNothing);
          expect(opened.reader.page, page + 1);
        }
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'continuous reading still scrolls after holding an image',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(
        tester,
        mode: ReaderMode.continuousTopToBottom,
      );
      try {
        final controller = opened.view.scrollController as ScrollController;
        final start = controller.offset;
        final finger = await tester.startGesture(
          imagePoint(tester, 'first', 1),
        );
        await tester.pump(const Duration(milliseconds: 750));
        for (var step = 0; step < 8; step++) {
          await finger.moveBy(const Offset(0, -24));
          await tester.pump(const Duration(milliseconds: 16));
        }
        await finger.up();
        await tester.pumpAndSettle();
        expect(controller.offset, greaterThan(start + 50));
        expect(find.text('Save Image'), findsNothing);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'moving away and back, a second finger or cancellation dismisses the hold',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        final point = imagePoint(tester, 'first', 1);
        for (final delay in [400, 750]) {
          final finger = await tester.startGesture(point);
          await tester.pump(Duration(milliseconds: delay));
          await finger.moveBy(const Offset(8, 8));
          await finger.moveTo(point);
          await tester.pump(const Duration(milliseconds: 400));
          await finger.up();
          await tester.pumpAndSettle();
          expect(find.text('Save Image'), findsNothing);
        }
        final canceled = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 750));
        await canceled.cancel();
        final first = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 750));
        final second = await tester.startGesture(point + const Offset(40, 0));
        await second.up();
        await first.up();
        await tester.pumpAndSettle();
        expect(find.text('Save Image'), findsNothing);
        expect(opened.reader.page, 1);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: mobilePlatforms,
  );

  testWidgets(
    'touch menu collects the pressed image in a two-image spread',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in [
        ReaderMode.galleryLeftToRight,
        ReaderMode.galleryRightToLeft,
      ]) {
        final opened = await openReader(tester, mode: mode, perScreen: 2);
        try {
          final point = imagePoint(tester, 'first', 2);
          expect(opened.reader.pageImageRange, (0, 2));
          final dynamic target = opened.view.getImageTargetByOffset(point);
          expect(target.provider.page, 2);
          expect(target.chapter, 1);
          await longPress(tester, point);
          expectActions(desktop: false);
          expect(find.text('Chapter 1 · Page 2'), findsOneWidget);
          await tester.tap(find.text('Collect the image'));
          await tester.pumpAndSettle();
          expectCollected('first', 2, 1);
          expect(opened.reader.page, 1);
          await longPress(tester, point);
          expect(find.text('Uncollect image'), findsOneWidget);
          await tester.tap(find.text('Uncollect image'));
          await tester.pumpAndSettle();
          expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'set as cover keeps the selected page after turning a spread',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester, perScreen: 2);
      try {
        await openImageMenu(tester, imagePoint(tester, 'first', 2));
        expect(find.text('Set as cover'), findsOneWidget);
        opened.reader.toNextPage();
        await tester.pumpAndSettle();
        expect(opened.reader.pageImageRange, (2, 4));
        await expectCoverFrom(tester, 'first', 2);
        expect(opened.reader.pageImageRange, (2, 4));
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  for (final imported in [true, false]) {
    testWidgets(
      'file-backed page sets an independent cover (imported: $imported)',
      (tester) => overrideIO(() async {
        final type = imported ? ComicType.local : ComicType(source.intKey);
        final comic = LocalComic(
          id: comicId,
          title: 'Image actions test',
          subtitle: '',
          tags: const [],
          directory: '${temp.path}/reader-cover-$imported',
          chapters: chapters,
          cover: 'cover.png',
          comicType: type,
          downloadedChapters: const ['first'],
          createdAt: DateTime.utc(2026),
        );
        final page = File('${comic.chapterDirectory('first')}/0.png');
        page.parent.createSync(recursive: true);
        page.writeAsBytesSync(imageBytes);
        await drain(tester, () => LocalManager().add(comic));
        final opened = await openReader(tester, comicType: type);
        try {
          final point = imagePoint(tester, 'first', 1);
          await longPress(tester, point);
          expect(find.text('Collect the image'), findsNothing);
          await tapSetAsCover(tester, 'Cover updated');
          final ref = ComicCoverStore.reference(type.sourceKey, comicId)!;

          await longPress(tester, point);
          page.deleteSync();
          await tapSetAsCover(tester, 'Failed to set the cover');
          expect(ComicCoverStore.reference(type.sourceKey, comicId), ref);
          expect(ComicCoverStore.fileFor(ref)!.readAsBytesSync(), imageBytes);
        } finally {
          await drain(
            tester,
            () => ComicCoverStore.reset(type.sourceKey, comicId),
          );
          await closeReader(tester, opened.history);
          LocalManager().remove(comicId, type);
        }
      }),
      variant: TargetPlatformVariant.only(TargetPlatform.android),
    );
  }

  testWidgets(
    'continuous menu uses the pressed image instead of the reading indicator',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(
        tester,
        mode: ReaderMode.continuousTopToBottom,
      );
      try {
        final point = imagePoint(tester, 'first', 2);
        expect(opened.reader.page, 1);
        await longPress(tester, point);
        expect(find.text('Chapter 1 · Page 2'), findsOneWidget);
        await tester.tap(find.text('Collect the image'));
        await tester.pumpAndSettle();
        expectCollected('first', 2, 1);

        await longPress(tester, point);
        await tester.tap(find.text('Favorite comic'));
        await tester.pumpAndSettle();
        final folder = find.widgetWithText(CheckboxListTile, favoriteFolder);
        expect(folder, findsOneWidget);
        await tester.ensureVisible(folder);
        await tester.runAsync(() async {
          await tester.tap(folder);
          await appdata.saveData(false);
        });
        await tester.pumpAndSettle();
        final manager = LocalFavoritesManager();
        expect(manager.find(comicId, ComicType(source.intKey)), [
          favoriteFolder,
        ]);
        final favorite = manager.getComic(
          favoriteFolder,
          comicId,
          ComicType(source.intKey),
        );
        expect(favorite.title, 'Image actions test');
        await tester.tap(find.text('Done'));
        await tester.pumpAndSettle();
        expect(folder, findsNothing);
        expect(opened.reader.page, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'cross-chapter menu preserves the pressed chapter and cache identity',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(
        tester,
        mode: ReaderMode.continuousTopToBottom,
        initialPage: 4,
        seamless: true,
      );
      try {
        final ScrollController controller = opened.view.scrollController;
        for (
          var i = 0;
          i < 30 && imageFinder('second', 1).evaluate().isEmpty;
          i++
        ) {
          await pumpIo(tester);
        }
        expect(
          imageFinder('second', 1),
          findsOneWidget,
          reason:
              'chapters=$chapterRequests; '
              'position=${opened.reader.chapter}:${opened.reader.page}; '
              'maxChapter=${opened.reader.maxChapter}; '
              'seamless=${opened.view.seamlessChapterReading}; '
              'providers=${tester.widgetList<ComicImage>(find.byType(ComicImage)).map((image) => image.image)}',
        );
        final nextTop = imageRect(tester, 'second', 1).top;
        controller.jumpTo(controller.offset + nextTop - 450);
        await tester.pumpAndSettle();
        expect(opened.reader.chapter, 1);
        const separatorPoint = Offset(215, 100);
        expect(opened.view.getImageTargetByOffset(separatorPoint), isNull);
        await longPress(tester, separatorPoint);
        expect(find.text('Collect the image'), findsNothing);
        expect(find.text('Set as cover'), findsNothing);
        final point = imagePoint(tester, 'second', 1);
        final dynamic target = opened.view.getImageTargetByOffset(point);
        expect(target.chapter, 2);
        expect(target.provider.eid, 'second');
        expect(target.provider.page, 1);
        cache.requests.clear();
        final bytes = await tester.runAsync<Uint8List>(
          () => target.provider.loadOriginal() as Future<Uint8List>,
        );
        expect(bytes, imageBytes);
        expect(
          cache.requests,
          contains(
            ImageDownloader.imageCacheKey(
              chapterImages['second']!.first,
              sourceKey,
              comicId,
              'second',
            ),
          ),
        );
        expect(cache.requests.any((key) => key.endsWith('@first')), isFalse);
        await longPress(tester, point);
        expect(find.text('Chapter 2 · Page 1'), findsOneWidget);
        await expectCoverFrom(tester, 'second', 1);
        await longPress(tester, point);
        await tester.tap(find.text('Collect the image'));
        await tester.pumpAndSettle();
        expectCollected('second', 1, 2);

        LocalManager().setNetworkBlocked(true);
        await longPress(tester, point);
        await tester.tap(find.text('Download chapter'));
        for (var i = 0; i < 100; i++) {
          await pumpIo(tester);
          if (LocalManager().downloadingTasks.isNotEmpty) break;
        }
        final tasks = LocalManager().downloadingTasks;
        expect(tasks, hasLength(1));
        final queued = tasks.single as ImagesDownloadTask;
        expect(queued.comicId, comicId);
        expect(queued.chapters, ['second']);
        expect(queued.isPaused, isTrue);
        await tester.pump(const Duration(seconds: 3));
        await longPress(tester, point);
        await tester.tap(find.text('Download chapter'));
        await tester.pumpAndSettle();
        expect(tasks, hasLength(1));
        expect(tasks.single, same(queued));
        expect(find.text('Download chapter'), findsNothing);
        expect(find.text('The comic is downloading'), findsOneWidget);
        await tester.pump(const Duration(seconds: 3));

        appdata.settings['quickCollectImage'] = 'DoubleTap';
        await doubleTap(tester, point);
        expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
        expect(tester.takeException(), isNull);
      } finally {
        LocalManager().cancelAll();
        LocalManager().setNetworkBlocked(false);
        await drain(tester, LocalManager().saveCurrentDownloadingTasks);
        final savedTasks = File('${temp.path}/downloading_tasks.json');
        final pendingTasks = File('${savedTasks.path}.tmp');
        // Concurrent queue saves can return before the active writer finishes.
        bool hasSavedEmptyQueue() =>
            savedTasks.existsSync() &&
            savedTasks.readAsStringSync() == '[]' &&
            !pendingTasks.existsSync();
        for (var i = 0; i < 100 && !hasSavedEmptyQueue(); i++) {
          await pumpIo(tester);
        }
        expect(hasSavedEmptyQueue(), isTrue);
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'desktop right-click opens once and retains its target after a page turn',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester, perScreen: 2);
      try {
        final gesture = await tester.startGesture(
          imagePoint(tester, 'first', 2),
          kind: PointerDeviceKind.mouse,
          buttons: kSecondaryMouseButton,
        );
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.text('Collect the image'), findsNothing);
        await gesture.up();
        await tester.pumpAndSettle();
        expectActions(desktop: true);
        expect(find.text('Settings'), findsOneWidget);
        expect(find.text('Chapters'), findsOneWidget);
        expect(find.text('Exit'), findsOneWidget);
        opened.reader.toNextPage();
        await tester.pumpAndSettle();
        expect(opened.reader.pageImageRange, (2, 4));
        await tester.tap(find.text('Collect the image'));
        await tester.pumpAndSettle();
        expectCollected('first', 2, 1);
        expect(find.text('Collect the image'), findsNothing);
        expect(tester.takeException(), isNull);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  testWidgets(
    'drag, cancellation, multiple fingers and mouse hold do not open actions',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        final point = imagePoint(tester, 'first', 1);
        final drag = await tester.startGesture(point);
        await drag.moveBy(const Offset(60, 0));
        await tester.pump(const Duration(milliseconds: 100));
        await drag.moveTo(point);
        await tester.pump(const Duration(milliseconds: 700));
        await drag.up();
        await tester.pumpAndSettle();
        expect(find.text('Collect the image'), findsNothing);

        final canceled = await tester.startGesture(point);
        await tester.pump(const Duration(milliseconds: 100));
        await canceled.cancel();
        await tester.pump(const Duration(milliseconds: 700));
        expect(find.text('Collect the image'), findsNothing);

        final first = await tester.startGesture(point, pointer: 10);
        await tester.pump(const Duration(milliseconds: 100));
        final second = await tester.startGesture(
          point + const Offset(30, 0),
          pointer: 11,
        );
        await tester.pump(const Duration(milliseconds: 100));
        await second.up();
        await tester.pump(const Duration(milliseconds: 700));
        await first.up();
        await tester.pumpAndSettle();
        expect(find.text('Collect the image'), findsNothing);

        final mouse = await tester.startGesture(
          point,
          kind: PointerDeviceKind.mouse,
        );
        await tester.pump(const Duration(milliseconds: 700));
        await mouse.up();
        await tester.pumpAndSettle();
        expect(find.text('Collect the image'), findsNothing);
        expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
        expect(tester.takeException(), isNull);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'gallery letterboxing does not target the current image',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester);
      try {
        const point = Offset(215, 70);
        expect(imageRect(tester, 'first', 1).contains(point), isFalse);
        expect(opened.view.getImageTargetByOffset(point), isNull);
        await openImageMenu(tester, point);
        if (App.isDesktop) expect(find.text('Settings'), findsOneWidget);
        expect(find.text('Collect the image'), findsNothing);
        expect(find.text('Set as cover'), findsNothing);
        expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
        expect(tester.takeException(), isNull);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.windows,
    }),
  );

  testWidgets(
    'none and zoom long-press choices retain their distinct behavior',
    (tester) async {
      tester.view.physicalSize = const Size(430, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final action in ['none', 'zoom']) {
        final opened = await openReader(tester, longPressAction: action);
        try {
          final gesture = await tester.startGesture(
            imagePoint(tester, 'first', 1),
          );
          await tester.pump(const Duration(milliseconds: 700));
          await tester.pump(const Duration(milliseconds: 300));
          expect(find.text('Collect the image'), findsNothing);
          expect(opened.view.isImageZoomed, action == 'zoom');
          await gesture.up();
          await tester.pumpAndSettle();
          expect(opened.view.isImageZoomed, isFalse);
          expect(tester.takeException(), isNull);
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'two-image contain gutters do not open image actions',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in [
        ReaderMode.galleryLeftToRight,
        ReaderMode.galleryRightToLeft,
      ]) {
        final opened = await openReader(tester, mode: mode, perScreen: 2);
        try {
          for (final point in [const Offset(20, 300), const Offset(880, 300)]) {
            expect(
              [
                imageRect(tester, 'first', 1),
                imageRect(tester, 'first', 2),
              ].any((rect) => rect.contains(point)),
              isTrue,
              reason:
                  'The pointer is inside a slot but outside its painted art',
            );
            expect(opened.view.getImageTargetByOffset(point), isNull);
            await longPress(tester, point);
            expect(find.text('Collect the image'), findsNothing);
          }
          expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant({
      TargetPlatform.android,
      TargetPlatform.iOS,
    }),
  );

  testWidgets(
    'vertical local reader zooms to 5x, pans, scrolls and keeps the tap fixed',
    (tester) => overrideIO(() async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final comic = LocalComic(
        id: comicId,
        title: 'Reader zoom test',
        subtitle: '',
        tags: const [],
        directory: '${temp.path}/reader-zoom',
        chapters: chapters,
        cover: 'cover.png',
        comicType: ComicType.local,
        downloadedChapters: const ['first', 'second'],
        createdAt: DateTime.utc(2026),
      );
      for (final chapter in comic.downloadedChapters) {
        final dir = Directory(comic.chapterDirectory(chapter));
        dir.createSync(recursive: true);
        for (var i = 0; i < 4; i++) {
          File('${dir.path}/$i.png').writeAsBytesSync(imageBytes);
        }
      }
      await drain(tester, () => LocalManager().add(comic));
      final opened = await openReader(
        tester,
        mode: ReaderMode.continuousTopToBottom,
        comicType: ComicType.local,
        seamless: true,
        initialPage: 2,
      );
      try {
        Rect page() => imageRect(tester, 'first', 2);
        final center = tester.getCenter(find.byType(Reader));
        await tester.dragFrom(center, const Offset(0, -90));
        await tester.pumpAndSettle();
        final initial = page();
        expect(initial.top, lessThan(0));
        const point = Offset(280, 240);
        final box = tester.renderObject<RenderBox>(imageFinder('first', 2));
        final local = box.globalToLocal(point);
        appdata.settings[TapGridProfile.settingKey] =
            TapGridProfile.antiAccidental().encode();
        await doubleTap(tester, point);
        expect(page().width / initial.width, closeTo(1.75, 0.01));
        expect(box.localToGlobal(local), offsetMoreOrLessEquals(point));
        await doubleTap(tester, point);
        expect(page(), rectMoreOrLessEquals(initial));
        expect(opened.history.page, 2);

        final left = await tester.startGesture(center - const Offset(16, 0));
        final right = await tester.startGesture(center + const Offset(16, 0));
        await tester.pump();
        for (final dx in [24.0, 32.0, 40.0, 80.0, 160.0, 190.0]) {
          await left.moveTo(center - Offset(dx, 0));
          await right.moveTo(center + Offset(dx, 0));
          await tester.pump();
        }
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        final zoomed = page();
        expect(zoomed.width / initial.width, closeTo(5, 0.01));

        await tester.dragFrom(center, const Offset(80, 0));
        await tester.pumpAndSettle();
        expect(page().left, greaterThan(zoomed.left));
        final ScrollController scroll = opened.view.scrollController;
        final beforeScroll = scroll.offset;
        await tester.dragFrom(center, const Offset(0, -160));
        await tester.pumpAndSettle();
        expect(scroll.offset, greaterThan(beforeScroll));
        expect(page().top, lessThan(zoomed.top));
        expect(page().width, closeTo(zoomed.width, 1));

        appdata.settings[TapGridProfile.settingKey] = '';
        appdata.settings['enableTapToTurnPages'] = true;
        Future<void> turn(double y) async {
          await tester.pump(const Duration(milliseconds: 350));
          await tester.tapAt(Offset(center.dx, y));
          await tester.pump(const Duration(milliseconds: 250));
          await tester.pumpAndSettle();
        }

        await turn(720);
        expect(opened.history.page, 3);
        expect(imageRect(tester, 'first', 3).top, closeTo(0, 1));
        // The page fits before zooming but is taller than the visible area now.
        appdata.settings['readerCenterPageOnTurn'] = true;
        await turn(80);
        expect(opened.history.page, 2);
        expect(page().top, closeTo(0, 1));
        expect(page().width, closeTo(zoomed.width, 1));
      } finally {
        await closeReader(tester, opened.history);
        LocalManager().remove(comicId, ComicType.local);
      }
    }),
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'zoomed spread targets its image and ignores it after a page turn',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final opened = await openReader(tester, perScreen: 2);
      try {
        final point = imagePoint(tester, 'first', 2);
        final left = await tester.startGesture(
          point - const Offset(80, 0),
          pointer: 20,
        );
        final right = await tester.startGesture(
          point + const Offset(80, 0),
          pointer: 21,
        );
        await tester.pump();
        await left.moveBy(const Offset(-80, 0));
        await right.moveBy(const Offset(80, 0));
        await tester.pump();
        await left.up();
        await right.up();
        await tester.pumpAndSettle();
        expect(opened.view.isImageZoomed, isTrue);
        final zoomedPoint = imagePoint(tester, 'first', 2);
        final dynamic target = opened.view.getImageTargetByOffset(zoomedPoint);
        expect(target.provider.page, 2);
        await longPress(tester, zoomedPoint);
        expect(find.text('Chapter 1 · Page 2'), findsOneWidget);
        await tester.tap(find.text('Collect the image'));
        await tester.pumpAndSettle();
        expectCollected('first', 2, 1);
        ImageFavoriteManager().deleteImageFavorite(
          ImageFavoriteManager().find(comicId, sourceKey)!.images.toList(),
        );

        opened.reader.toNextPage();
        await tester.pumpAndSettle();
        expect(opened.reader.pageImageRange, (2, 4));
        final nextPoint = imagePoint(tester, 'first', 3);
        final dynamic nextTarget = opened.view.getImageTargetByOffset(
          nextPoint,
        );
        expect(nextTarget.provider.page, 3);
        await longPress(tester, nextPoint);
        expect(find.text('Chapter 1 · Page 3'), findsOneWidget);
        await tester.tap(find.text('Collect the image'));
        await tester.pumpAndSettle();
        expectCollected('first', 3, 1);
        expect(tester.takeException(), isNull);
      } finally {
        await closeReader(tester, opened.history);
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'double-tap collection uses the pressed image in gallery and continuous modes',
    (tester) async {
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in [
        ReaderMode.galleryLeftToRight,
        ReaderMode.galleryRightToLeft,
        ReaderMode.continuousTopToBottom,
      ]) {
        tester.view.physicalSize = mode.isGallery
            ? const Size(900, 600)
            : const Size(430, 900);
        final opened = await openReader(
          tester,
          mode: mode,
          perScreen: mode.isGallery ? 2 : 1,
          quickCollectImage: 'DoubleTap',
        );
        try {
          expect(opened.reader.page, 1);
          final point = imagePoint(tester, 'first', 2);
          await doubleTap(tester, point);
          expectCollected('first', 2, 1);
          expect(find.text('Image actions'), findsNothing);
          await doubleTap(tester, point);
          expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  testWidgets(
    'swipe collection keeps the pointer-down image across a moving boundary',
    (tester) async {
      tester.view.physicalSize = const Size(900, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      for (final mode in [
        ReaderMode.galleryLeftToRight,
        ReaderMode.galleryRightToLeft,
        ReaderMode.continuousLeftToRight,
        ReaderMode.continuousRightToLeft,
      ]) {
        final opened = await openReader(
          tester,
          mode: mode,
          perScreen: mode.isGallery ? 2 : 1,
          quickCollectImage: 'Swipe',
        );
        try {
          await tester.pump(const Duration(milliseconds: 250));
          final rect = imageRect(tester, 'first', 1);
          final reverse =
              mode == ReaderMode.galleryRightToLeft ||
              mode == ReaderMode.continuousRightToLeft;
          final point = Offset(
            reverse ? rect.left + 0.1 : rect.right - 0.1,
            250,
          );
          final direction = reverse ? 1.0 : -1.0;
          final dynamic before = opened.view.getImageTargetByOffset(point);
          expect(before.provider.page, 1);
          final swipe = await tester.startGesture(point);
          for (final distance in [19.0, 31.0, 1.0]) {
            await swipe.moveBy(Offset(direction * distance, 0));
            await tester.pump();
          }
          final dynamic moved = opened.view.getImageTargetByOffset(point);
          expect(
            moved.provider.page,
            2,
            reason:
                '$mode moves a different image under the original point; '
                'initial=$rect; now=${imageRect(tester, 'first', 1)}',
          );
          await swipe.moveBy(const Offset(0, 190));
          await swipe.up();
          await tester.pumpAndSettle();
          expect(
            ImageFavoriteManager().find(comicId, sourceKey),
            isNotNull,
            reason: '$mode collects after a completed cross-axis swipe',
          );
          expectCollected('first', 1, 1);
          ImageFavoriteManager().deleteImageFavorite(
            ImageFavoriteManager().find(comicId, sourceKey)!.images.toList(),
          );

          final cancel = await tester.startGesture(
            imagePoint(tester, 'first', 1),
          );
          await cancel.moveBy(const Offset(0, 190));
          await cancel.cancel();
          await tester.pumpAndSettle();
          expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);

          final multiPoint = imagePoint(tester, 'first', 1);
          final first = await tester.startGesture(multiPoint, pointer: 40);
          await first.moveBy(const Offset(0, 190));
          final second = await tester.startGesture(
            multiPoint + const Offset(30, 0),
            pointer: 41,
          );
          await second.up();
          await first.up();
          await tester.pumpAndSettle();
          expect(ImageFavoriteManager().find(comicId, sourceKey), isNull);
          expect(tester.takeException(), isNull);
        } finally {
          await closeReader(tester, opened.history);
        }
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );
}
