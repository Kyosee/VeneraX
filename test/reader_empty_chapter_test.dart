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
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/network/images.dart';
import 'package:venera/pages/reader/reader.dart';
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
  @override
  Future<File?> findCache(String key, [int duration = 604800000]) async {
    return keys.contains(key) ? page : null;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sourceKey = 'reader_empty_chapter_test';
  const comicId = 'four-page-strip';
  const chapterId = 'chapter';
  final images = [
    for (var page = 1; page <= 4; page++)
      'https://reader-test.invalid/$page.png',
  ];
  late Directory temp;
  late ComicSource source;
  var chapterRequests = 0;
  var input = 'healthy';

  setUpAll(() async {
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('reader-empty-chapter-');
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
      'Reader error test',
      sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      null,
      null,
      (id, chapter) async {
        chapterRequests++;
        if (input == 'empty') return const Res(<String>[]);
        if (input == '500') return const Res.error('Invalid Status Code: 500');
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

  testWidgets(
    'empty chapters show an error and retry without losing the opening page',
    (tester) async {
      addTearDown(tester.view.reset);
      for (final mode in ['galleryLeftToRight', 'continuousTopToBottom']) {
        for (final scenario in ['empty', '500', 'healthy']) {
          input = scenario;
          chapterRequests = 0;
          appdata.settings['language'] = 'en-US';
          appdata.settings['readerMode'] = mode;
          appdata.settings['adaptiveReading'] = false;
          appdata.settings['enableContinuousChapterReading'] = false;
          appdata.settings['showChapterComments'] = false;
          appdata.settings['enableClockAndBatteryInfoInReader'] = false;
          appdata.settings['enableTurnPageByVolumeKey'] = false;
          appdata.settings['autoRemoveFromReadLater'] = false;
          appdata.settings['enablePageAnimation'] = false;
          appdata.settings['preloadImageCount'] = 0;
          tester.view.physicalSize = const Size(430, 900);
          tester.view.devicePixelRatio = 1;
          final history = History.fromMap({
            'id': comicId,
            'type': source.intKey,
            'title': 'Diagnostic chapter',
            'ep': 1,
            'page': 2,
          });
          Future<void> pumpIo() async {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 20));
          }

          final previousHandler = FlutterError.onError;
          final errors = <FlutterErrorDetails>[];
          FlutterError.onError = (details) {
            errors.add(details);
          };
          try {
            await tester.pumpWidget(
              MaterialApp(
                navigatorKey: App.rootNavigatorKey,
                home: Scaffold(
                  body: Reader(
                    type: ComicType(source.intKey),
                    cid: comicId,
                    name: 'Diagnostic chapter',
                    chapters: const ComicChapters({chapterId: 'Chapter'}),
                    history: history,
                    initialChapter: 1,
                    initialPage: 2,
                    author: '',
                    tags: const [],
                  ),
                ),
              ),
            );
            final dynamic reader = tester.state(find.byType(Reader));
            for (var i = 0; i < 80; i++) {
              await pumpIo();
              if (chapterRequests > 0 &&
                  !reader.isLoading &&
                  PaintingBinding.instance.imageCache.pendingImageCount == 0) {
                break;
              }
            }
            await tester.pump();
            expect(chapterRequests, 1);
            expect(reader.isLoading, isFalse);
            final clampErrors = errors.where(
              (e) =>
                  e.exception.toString() == 'Invalid argument(s): 1' &&
                  e.stack.toString().contains(
                    '_ReaderScaffoldState.buildBottom',
                  ),
            );
            if (scenario == 'empty') {
              expect(reader.images, isNull);
              expect(
                find.text('No images were returned for this chapter'),
                findsOneWidget,
              );
              expect(clampErrors, isEmpty);
              expect(history.page, 2);
              input = 'healthy';
              await tester.tap(find.text('Retry'));
              for (var i = 0; i < 80; i++) {
                await pumpIo();
                if (chapterRequests == 2 &&
                    !reader.isLoading &&
                    PaintingBinding.instance.imageCache.pendingImageCount ==
                        0) {
                  break;
                }
              }
              expect(chapterRequests, 2);
              expect(reader.maxPage, 4);
              expect(reader.page, 2);
              expect(
                find.text('No images were returned for this chapter'),
                findsNothing,
              );
            } else if (scenario == '500') {
              expect(reader.images, isNull);
              expect(
                find.text(
                  'The service is temporarily unable to process the request. Please try again later.',
                ),
                findsOneWidget,
              );
              expect(find.text('Invalid Status Code: 500'), findsNothing);
              expect(clampErrors, isEmpty);
            } else {
              expect(reader.maxPage, 4);
              expect(reader.page, 2);
              expect(clampErrors, isEmpty);
            }
            expect(
              errors,
              isEmpty,
              reason: 'Reader must not report other framework errors',
            );
          } finally {
            FlutterError.onError = previousHandler;
            await tester.pumpWidget(const SizedBox());
            var saved = false;
            unawaited(
              HistoryManager()
                  .addHistoryAsync(history)
                  .then((_) => saved = true),
            );
            for (var i = 0; i < 500 && !saved; i++) {
              await pumpIo();
            }
            expect(
              saved,
              isTrue,
              reason: 'History writes must settle before cleanup',
            );
            await tester.pump(const Duration(minutes: 2));
            var drained = false;
            unawaited(
              DatabaseGateway.instance
                  .runExclusive(() async {})
                  .then((_) => drained = true),
            );
            for (var i = 0; i < 500 && !drained; i++) {
              await pumpIo();
            }
            expect(
              drained,
              isTrue,
              reason: 'Database work must finish in the widget-test clock',
            );
          }
        }
      }
    },
    timeout: const Timeout(Duration(seconds: 60)),
  );
}
