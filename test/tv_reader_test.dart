import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart' show overrideIO;
import 'package:venera/foundation/image_provider/reader_image.dart';

import 'fixtures/avif_page.dart';

class _TvAvifProbe extends ReaderImageProvider {
  const _TvAvifProbe() : super('memory://tv-avif', null, 'comic', 'chapter', 1);

  @override
  Future<Uint8List> load(chunkEvents, checkStop) async => avifPageBytes();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const sourceKey = 'tv_reader_test';
  const chapters = ComicChapters({'one': 'Chapter one', 'two': 'Chapter two'});
  late Directory temp;
  late ComicSource source;
  late String imageUrl;

  setUpAll(() async {
    enableTvApp();
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('venera-tv-reader-');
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
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.blue, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(180, 720);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('${temp.path}/strip.png');
    await file.writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
    picture.dispose();
    imageUrl = 'file://${file.path}';
    source = ComicSource(
      'TV test',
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
      (id, chapter) async => Res([imageUrl, imageUrl]),
      null,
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
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    ComicSourceManager().remove(sourceKey);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    Log.isMuted = false;
    await temp.delete(recursive: true);
  });

  test('TV decode bounds include strips, panoramas and small pages', () {
    for (final (w, h) in [
      (200, 80000),
      (80000, 200),
      (4096, 4096),
      (180, 720),
    ]) {
      final size = tvDecodeSize(w, h);
      expect(size.width! * size.height!, lessThanOrEqualTo(4 << 20));
      expect(size.width, inInclusiveRange(1, 8192));
      expect(size.height, inInclusiveRange(1, 8192));
      expect(
        (size.width! - size.height! * w / h).abs(),
        lessThanOrEqualTo(w / h + 1),
      );
    }
    expect(tvDecodeSize(180, 720).height, 720);
  });

  test(
    'TV adaptive probing skips AVIF instead of decoding full-size pixels',
    () async {
      await expectLater(
        const _TvAvifProbe().readDimensions(
          () {},
          readHeader: (_) async {
            throw const FormatException('Unsupported AVIF header');
          },
        ),
        throwsFormatException,
      );
    },
  );

  Future<void> until(
    WidgetTester tester,
    bool Function() ready,
    String why,
  ) async {
    for (var i = 0; i < 250 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 8)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(
      ready(),
      isTrue,
      reason:
          '$why; text=${tester.widgetList<Text>(find.byType(Text)).map((w) => w.data)}, focus=${FocusManager.instance.primaryFocus}, images=${find.byType(ComicImage).evaluate().length}',
    );
  }

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pump();
  }

  Future<void> shelf(WidgetTester tester, ReaderMode mode, String id) async {
    for (final entry in {
      'language': 'en-US',
      'readerMode': mode.key,
      'adaptiveReading': false,
      'tvLayoutMode': null,
      'tvFitWidth': true,
      'enablePageAnimation': false,
      'enableTurnPageByVolumeKey': false,
      'enableClockAndBatteryInfoInReader': false,
      'enableContinuousChapterReading': true,
      'autoRemoveFromReadLater': false,
      'autoPageTurningInterval': 5,
    }.entries) {
      appdata.settings[entry.key] = entry.value;
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        navigatorObservers: [App.rootRouteObserver],
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              autofocus: true,
              child: const Text('Open'),
              onPressed: () {
                final history =
                    HistoryManager()
                        .getAll()
                        .where((h) => h.id == id)
                        .firstOrNull ??
                    History.fromMap({
                      'id': id,
                      'type': source.intKey,
                      'title': id,
                      'ep': 1,
                      'page': 1,
                    });
                Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      body: Reader(
                        cid: id,
                        name: id,
                        type: ComicType(source.intKey),
                        chapters: chapters,
                        history: history,
                        initialChapter: history.ep,
                        initialPage: history.page,
                        author: '',
                        tags: const [],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
    await tester.pump();
    await press(tester, LogicalKeyboardKey.enter);
  }

  Future<void> leave(WidgetTester tester) async {
    await tester.binding.handlePopRoute();
    await until(
      tester,
      () => find.byType(Reader).evaluate().isEmpty,
      'back saves and exits',
    );
    await tester.pump(const Duration(minutes: 2));
    var drained = false;
    // Keep the shared queue's tail outside this test's fake clock.
    await tester.runAsync(() async {
      DatabaseGateway.instance
          .runExclusive(() async {})
          .then((_) => drained = true);
    });
    await until(tester, () => drained, 'reader database queue drained');
  }

  testWidgets('TV reader errors keep unsupported downloads out of the UI', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    const id = 'tv-missing-chapter';
    final type = ComicType(source.intKey);
    await tester.runAsync(
      () => LocalManager().add(
        LocalComic(
          id: id,
          title: id,
          subtitle: '',
          tags: const [],
          directory: '${temp.path}/missing-tv-chapter',
          chapters: chapters,
          cover: 'cover.png',
          comicType: type,
          downloadedChapters: const ['one'],
          createdAt: DateTime.utc(2026),
        ),
      ),
    );
    try {
      await shelf(tester, ReaderMode.galleryLeftToRight, id);
      await until(
        tester,
        () => find
            .textContaining('Local files are missing or damaged')
            .evaluate()
            .isNotEmpty,
        'missing chapter error is shown',
      );
      expect(find.text('Download this chapter again'), findsNothing);
    } finally {
      await leave(tester);
      LocalManager().remove(id, type);
    }
  });

  /// Whether a single control holding [finder] has the focus, rather than a
  /// container such as the reader itself.
  bool focusHolds(Finder finder) {
    final node = FocusManager.instance.primaryFocus;
    final focused = node?.context;
    if (node == null || focused == null || node is FocusScopeNode) {
      return false;
    }
    if (node.descendants.any((d) => d.canRequestFocus)) return false;
    return find
        .descendant(
          of: find.byElementPredicate((e) => identical(e, focused)),
          matching: finder,
        )
        .evaluate()
        .isNotEmpty;
  }

  /// Presses each of [keys] in turn until [reached], up to 12 times each.
  Future<void> moveFocus(
    WidgetTester tester,
    List<LogicalKeyboardKey> keys,
    bool Function() reached,
    String why,
  ) async {
    for (final key in keys) {
      for (var i = 0; i < 12 && !reached(); i++) {
        await press(tester, key);
      }
    }
    expect(
      reached(),
      isTrue,
      reason: '$why; focus=${FocusManager.instance.primaryFocus}',
    );
  }

  testWidgets(
    'D-pad reads a gallery and a strip, changes layout, confirms chapters and resumes history',
    (tester) => overrideIO(() async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final nextPrompt = find.textContaining('Press again or OK to continue');
      final oldBytes = PaintingBinding.instance.imageCache.maximumSizeBytes;
      await shelf(tester, ReaderMode.galleryLeftToRight, 'remote');
      final images = find.byType(ComicImage);
      await until(
        tester,
        () => find
            .byType(RawImage)
            .evaluate()
            .any((e) => (e.widget as RawImage).image != null),
        'tall image decoded',
      );
      expect(
        PaintingBinding.instance.imageCache.maximumSizeBytes,
        lessThanOrEqualTo(64 << 20),
      );
      ScrollPosition position() => Scrollable.of(
        tester.element(images.first),
        axis: Axis.vertical,
      ).position;
      expect(position().maxScrollExtent, greaterThan(0));
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(position().pixels, greaterThan(0));
      await press(tester, LogicalKeyboardKey.arrowUp);
      expect(position().pixels, 0);

      // OK shows the controls on Reading settings; OK again opens the drawer
      // on the current layout.
      await press(tester, LogicalKeyboardKey.select);
      expect(focusHolds(find.text('Reading settings')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(focusHolds(find.text('Fit width')), isTrue);
      // The wide test font can wrap the chips, leaving Fit page above.
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowLeft, LogicalKeyboardKey.arrowUp],
        () => focusHolds(find.text('Fit page')),
        'fit page chip',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(appdata.settings['tvLayoutMode'], 'fitPage');
      expect(appdata.settings['tvFitWidth'], false);
      // Down lands on the preload chip nearest the mode chip above it.
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowDown],
        () => ['0', '1', '2'].any((n) => focusHolds(find.text(n))),
        'preload chips',
      );
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowLeft],
        () => focusHolds(find.text('0')),
        'no preloading chip',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(appdata.settings['tvPreloadCount'], 0);
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowDown],
        () =>
            focusHolds(find.text('Decrease')) ||
            focusHolds(find.text('Increase')),
        'interval buttons',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(appdata.settings['autoPageTurningInterval'], isNot(5));

      // Back closes the drawer only; the scrubber then turns pages and OK on
      // it hides the controls.
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Fit page'), findsNothing);
      expect(focusHolds(find.text('Reading settings')), isTrue);
      await press(tester, LogicalKeyboardKey.arrowUp);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(find.textContaining('2 / 2'), findsOneWidget);
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Reading settings'), findsNothing);
      // Menu opens and closes the controls as well.
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(focusHolds(find.text('Reading settings')), isTrue);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('Reading settings'), findsNothing);
      final dynamic first = tester.state(find.byType(Reader));
      expect((first.chapter, first.page), (1, 2));
      expect(
        Scrollable.maybeOf(tester.element(images.first), axis: Axis.vertical),
        isNull,
      );
      expect(find.textContaining('2/2'), findsWidgets);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pump();
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowLeft);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
      expect(nextPrompt, findsNothing);

      // At the chapter end the prompt times out or Back dismisses it; a
      // second press moves on.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(nextPrompt, findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      expect(nextPrompt, findsNothing);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(nextPrompt, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(nextPrompt, findsNothing);
      expect((first.chapter, first.page), (1, 2));
      // Menu shows the controls instead of taking the prompt.
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(nextPrompt, findsOneWidget);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(nextPrompt, findsNothing);
      expect(focusHolds(find.text('Reading settings')), isTrue);
      await press(tester, LogicalKeyboardKey.contextMenu);
      expect(find.text('Reading settings'), findsNothing);
      expect((first.chapter, first.page), (1, 2));
      await press(tester, LogicalKeyboardKey.arrowRight);
      await press(tester, LogicalKeyboardKey.arrowRight);
      expect(nextPrompt, findsNothing);
      final dynamic second = tester.state(find.byType(Reader));
      expect((second.chapter, second.page), (2, 1));
      await press(tester, LogicalKeyboardKey.arrowRight);
      await leave(tester);
      final saved = HistoryManager().getAll().singleWhere(
        (h) => h.id == 'remote',
      );
      expect((saved.ep, saved.page), (2, 2));
      expect(PaintingBinding.instance.imageCache.maximumSizeBytes, oldBytes);
      await press(tester, LogicalKeyboardKey.enter);
      final dynamic reader = tester.state(find.byType(Reader));
      expect((reader.chapter, reader.page), (2, 2));
      await leave(tester);
      await tester.pumpWidget(const SizedBox());
      await shelf(tester, ReaderMode.continuousTopToBottom, 'strip');
      final image = find.byType(ComicImage).first;
      await until(
        tester,
        () => find
            .byType(RawImage)
            .evaluate()
            .any((e) => (e.widget as RawImage).image != null),
        'strip decoded',
      );
      final stripPosition = Scrollable.of(
        tester.element(image),
        axis: Axis.vertical,
      ).position;
      expect(
        tester.getSize(image).width,
        tester.getSize(find.byType(Reader)).width,
      );
      await press(tester, LogicalKeyboardKey.arrowDown);
      expect(stripPosition.pixels, greaterThan(0));
      for (var i = 0; i < 40 && nextPrompt.evaluate().isEmpty; i++) {
        await press(tester, LogicalKeyboardKey.arrowDown);
      }
      expect(nextPrompt, findsOneWidget);
      final dynamic strip = tester.state(find.byType(Reader));
      expect((strip.chapter, strip.page), (1, 2));
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(nextPrompt, findsNothing);

      // Auto scrolling started from the drawer stops at the chapter end.
      await press(tester, LogicalKeyboardKey.select);
      await press(tester, LogicalKeyboardKey.select);
      expect(focusHolds(find.text('Fit width')), isTrue);
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowDown],
        () => focusHolds(find.text('Page')) || focusHolds(find.text('Scroll')),
        'auto page turning mode chips',
      );
      if (!focusHolds(find.text('Scroll'))) {
        await press(tester, LogicalKeyboardKey.arrowRight);
      }
      expect(focusHolds(find.text('Scroll')), isTrue);
      await press(tester, LogicalKeyboardKey.select);
      expect(appdata.settings['autoPageTurningMode'], 'scroll');
      final oldSpeed = appdata.settings['autoScrollSpeed'];
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowDown],
        () =>
            focusHolds(find.text('Decrease')) ||
            focusHolds(find.text('Increase')),
        'scroll speed buttons',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(appdata.settings['autoScrollSpeed'], isNot(oldSpeed));
      await moveFocus(
        tester,
        [LogicalKeyboardKey.arrowDown],
        () => focusHolds(find.text('Auto Page Turning')),
        'start button',
      );
      await press(tester, LogicalKeyboardKey.select);
      expect(find.text('Reading settings'), findsNothing);
      for (var i = 0; i < 16 && nextPrompt.evaluate().isEmpty; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      expect(nextPrompt, findsOneWidget);
      expect(strip.chapter, 1);
      expect(strip.autoPageTurning, false);
      // OK on the prompt moves on.
      await press(tester, LogicalKeyboardKey.select);
      expect(nextPrompt, findsNothing);
      expect(strip.chapter, 2);
      await leave(tester);
    }),
  );
}
