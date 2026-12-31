import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/foundation/tap_grid.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';

const _sourceKey = 'chapter_comments_turn_test';
const _comicId = 'comments-turn';
const _chapters = ComicChapters({'ep1': 'One', 'ep2': 'Two', 'ep3': 'Three'});
const _pages = 3;

String _imageKey(String ep, int page) => 'file://turn-$ep-$page.png';

ComicSource _source() => ComicSource(
  'Chapter comments turn test',
  _sourceKey,
  null,
  null,
  null,
  null,
  const [],
  null,
  null,
  null,
  null,
  (id, ep) async => Res([for (var p = 1; p <= _pages; p++) _imageKey(ep!, p)]),
  null,
  null,
  '',
  '',
  '1.0.0',
  null,
  null,
  (comic, ep, page, reply) async => Res([
    for (var i = 0; i < 3; i++)
      Comment.fromJson({'userName': 'Reader $i', 'content': 'Comment $i'}),
  ], subData: 2),
  (comic, ep, content, reply) async => const Res(true),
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

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const memoryChannel = MethodChannel('flutter_memory_info');
  late Directory temp;

  setUpAll(() async {
    // Widget tests do not register the native memory plugin on Unix hosts.
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      (call) async =>
          call.method == 'getFreePhysicalMemorySize' ? 4 << 30 : null,
    );
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('comments-turn-');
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
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      null,
    );
    Log.isMuted = false;
    temp.deleteSync(recursive: true);
  });

  Future<dynamic> open(
    WidgetTester tester,
    String mode, {
    int chapter = 1,
    bool comments = true,
    bool tapToTurn = true,
    TapGridProfile? profile,
    Size viewport = const Size(400, 800),
    EdgeInsets inset = EdgeInsets.zero,
  }) async {
    for (final entry in <String, dynamic>{
      'language': 'en-US',
      'readerMode': mode,
      'adaptiveReading': false,
      'readerScreenPicNumberForPortrait': 1,
      'readerScreenPicNumberForLandscape': 1,
      'showSingleImageOnFirstPage': false,
      'splitWidePages': 'off',
      'showChapterComments': comments,
      'showChapterCommentsAtEnd': comments,
      'enableContinuousChapterReading': true,
      'enableClockAndBatteryInfoInReader': false,
      'enableTurnPageByVolumeKey': false,
      'autoRemoveFromReadLater': false,
      'enablePageAnimation': false,
      'enableTapToTurnPages': tapToTurn,
      'enableCustomTapZones': false,
      TapGridProfile.settingKey: profile?.encode() ?? '',
      'reverseTapToTurnPages': false,
      'enableDoubleTapToZoom': false,
      'quickCollectImage': 'No',
      'readerCenterPageOnTurn': false,
      'readerPageSpacing': 0.0,
      'blockedCommentWords': <String>[],
    }.entries) {
      appdata.settings[entry.key] = entry.value;
    }
    tester.view.physicalSize = viewport;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = _source();
    ComicSourceManager().add(source);
    for (final ep in _chapters.ids) {
      for (var page = 1; page <= _pages; page++) {
        final provider = ReaderImageProvider(
          _imageKey(ep, page),
          _sourceKey,
          _comicId,
          ep,
          page,
          enableResize: mode.startsWith('continuous'),
        );
        final pixels = await tester.runAsync(
          () => createTestImage(width: 300, height: 450),
        );
        PaintingBinding.instance.imageCache.putIfAbsent(
          provider,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: pixels!)),
          ),
        );
      }
    }
    final history = History.fromMap({
      'id': _comicId,
      'type': source.intKey,
      'title': 'Comments turn',
      'ep': chapter,
      'page': 1,
    });
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: Scaffold(
          body: Padding(
            padding: inset,
            child: Reader(
              type: ComicType(source.intKey),
              cid: _comicId,
              name: 'Comments turn',
              chapters: _chapters,
              history: history,
              initialChapter: chapter,
              initialPage: 1,
              author: '',
              tags: const [],
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return tester.state(find.byType(Reader));
  }

  Future<void> close(WidgetTester tester) async {
    final history = tester.widget<Reader>(find.byType(Reader)).history;
    await tester.pumpWidget(const SizedBox());
    var saved = false;
    unawaited(
      HistoryManager().addHistoryAsync(history).then((_) => saved = true),
    );
    for (var i = 0; i < 500 && !saved; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(saved, isTrue);
    await tester.pump(const Duration(minutes: 2));
    var drained = false;
    unawaited(
      DatabaseGateway.instance
          .runExclusive(() async {})
          .then((_) => drained = true),
    );
    for (var i = 0; i < 500 && !drained; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(drained, isTrue);
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
    ComicSourceManager().remove(_sourceKey);
  }

  Future<void> checkTurnBackOntoComments(WidgetTester tester) async {
    var reader = await open(tester, 'galleryLeftToRight', chapter: 2);
    expect((reader.chapter, reader.page), (2, 1));
    await tester.fling(find.byType(Reader), const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect(reader.chapter, 1);
    expect(reader.isOnChapterCommentsPage, isTrue);
    expect(reader.page, reader.totalPages);
    expect(find.byType(EmbeddedChapterCommentsPage), findsOneWidget);
    // One more turn back shows the chapter's last image.
    await tester.fling(find.byType(Reader), const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (1, _pages));
    expect(reader.isOnChapterCommentsPage, isFalse);
    expect(tester.takeException(), isNull);
    await close(tester);

    // Tapping back from the first page goes the same way. Right after opening,
    // so the switch lands inside the pending neighbour precache.
    reader = await open(tester, 'galleryLeftToRight', chapter: 2);
    await tester.tapAt(const Offset(50, 450));
    await tester.pumpAndSettle();
    expect(reader.chapter, 1);
    expect(reader.isOnChapterCommentsPage, isTrue);
    await tester.tapAt(const Offset(50, 450));
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (1, _pages));
    expect(tester.takeException(), isNull);
    await close(tester);

    reader = await open(
      tester,
      'galleryLeftToRight',
      chapter: 2,
      comments: false,
    );
    await tester.fling(find.byType(Reader), const Offset(300, 0), 1500);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (1, _pages));
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  dynamic scaffoldOf(WidgetTester tester) => tester.state(
    find.byWidgetPredicate((w) => w.runtimeType.toString() == '_ReaderScaffold'),
  );

  Future<void> openToolbar(WidgetTester tester) async {
    final dynamic scaffold = scaffoldOf(tester);
    if (!scaffold.isOpen) scaffold.openOrClose();
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isTrue);
  }

  // Blank comment area: the tap zones are the outer 30% of the 400px width.
  const leftBlank = Offset(50, 450);
  const centerBlank = Offset(200, 450);
  const rightBlank = Offset(350, 450);

  Future<void> checkGalleryCommentsTaps(WidgetTester tester) async {
    final reader = await open(tester, 'galleryLeftToRight');
    final dynamic scaffold = scaffoldOf(tester);
    for (var i = 0; i < _pages; i++) {
      await tester.tapAt(rightBlank);
      await tester.pumpAndSettle();
    }
    expect(reader.isOnChapterCommentsPage, isTrue);

    final commentText = find.text('Comment 0').first;
    await openToolbar(tester);
    await tester.tap(commentText);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);
    expect(reader.isOnChapterCommentsPage, isTrue);

    // The middle of the comments never opens the bars.
    await tester.tapAt(centerBlank);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);
    expect(reader.isOnChapterCommentsPage, isTrue);

    // Controls in a tap zone keep working and don't turn the page.
    await tester.tap(find.byIcon(Icons.send));
    await tester.pumpAndSettle();
    expect(reader.isOnChapterCommentsPage, isTrue);
    final input = tester.getCenter(find.byType(TextField));
    await tester.tapAt(Offset(300, input.dy));
    await tester.pumpAndSettle();
    final editable = tester.state<EditableTextState>(
      find.descendant(
        of: find.byType(TextField),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.widget.focusNode.hasFocus, isTrue);
    expect(reader.isOnChapterCommentsPage, isTrue);
    // With the input focused, a tap only puts the keyboard away.
    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    expect(editable.widget.focusNode.hasFocus, isFalse);
    expect(reader.isOnChapterCommentsPage, isTrue);

    // Comment text on the left turns back to the last image.
    await tester.tap(commentText);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (1, _pages));

    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    expect(reader.isOnChapterCommentsPage, isTrue);
    // On from the comments opens the next chapter.
    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (2, 1));

    // No page turns while a chapter loads.
    reader.isLoading = true;
    expect(reader.toNextPage(), isFalse);
    reader.isLoading = false;
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  Future<void> checkContinuousCommentsTaps(WidgetTester tester) async {
    final reader = await open(tester, 'continuousLeftToRight');
    final dynamic scaffold = scaffoldOf(tester);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!;
    final comments = find.byKey(const ValueKey('chapter-comments-1'));

    Future<void> showComments() async {
      // Built only once scrolled near.
      for (var i = 0; i < 20 && comments.evaluate().isEmpty; i++) {
        scroll.jumpTo(scroll.offset + 300);
        await tester.pumpAndSettle();
      }
      final left = tester.getTopLeft(comments).dx;
      scroll.jumpTo(scroll.offset + left);
      await tester.pumpAndSettle();
      await tester.pump(const Duration(milliseconds: 400));
      expect(tester.getTopLeft(comments).dx, moreOrLessEquals(0));
      expect((reader.chapter, reader.page), (1, _pages));
    }

    await showComments();
    await openToolbar(tester);
    await tester.tap(
      find.descendant(of: comments, matching: find.text('Comment 0')).first,
    );
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);

    // Back from the comments shows the chapter's last image whole.
    await tester.tapAt(leftBlank);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect((reader.chapter, reader.page), (1, _pages));
    final last = tester.getTopLeft(find.byWidgetPredicate(
      (w) =>
          w is ComicImage &&
          (w.image as ReaderImageProvider).imageKey == _imageKey('ep1', _pages),
    ));
    expect(last.dx, moreOrLessEquals(0));

    await showComments();
    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect((reader.chapter, reader.page), (2, 1));
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  void setGrid(TapGridProfile profile) {
    appdata.settings[TapGridProfile.settingKey] = profile.encode();
  }

  Future<void> checkGridGallery(WidgetTester tester, String mode) async {
    final preset = TapGridProfile.antiAccidental();
    final reader = await open(
      tester,
      mode,
      comments: false,
      tapToTurn: false,
      profile: preset,
    );
    final dynamic scaffold = scaffoldOf(tester);

    Future<void> tap(
      Offset point, {
      PointerDeviceKind kind = PointerDeviceKind.touch,
    }) async {
      await tester.tapAt(point, kind: kind);
      await tester.pumpAndSettle();
    }

    // All eight peripheral cells consume a tap while old tap-to-turn is off.
    for (final y in [130.0, 400.0, 670.0]) {
      for (final x in [60.0, 200.0, 340.0]) {
        if (x == 200 && y == 400) continue;
        await tap(Offset(x, y));
        expect(scaffold.isOpen, isFalse);
        expect(reader.page, 1);
      }
    }
    await tap(centerBlank);
    expect(scaffold.isOpen, isTrue);
    await tap(leftBlank, kind: PointerDeviceKind.mouse);
    expect(scaffold.isOpen, isTrue);
    expect(reader.page, 1);
    await tap(centerBlank, kind: PointerDeviceKind.mouse);
    expect(scaffold.isOpen, isFalse);

    // Explicit page actions do not depend on direction or old tap mode.
    final custom = preset
        .withAction(3, TapGridAction.next)!
        .withAction(5, TapGridAction.prev)!;
    setGrid(custom);
    await tap(leftBlank);
    expect(reader.page, 2);
    expect(scaffold.isOpen, isFalse);
    await tap(rightBlank);
    expect(reader.page, 1);

    // Disabling the profile restores the previous switch and 30% edge logic.
    setGrid(custom.withEnabled(false));
    await tap(leftBlank);
    expect(scaffold.isOpen, isTrue);
    expect(reader.page, 1);
    await tap(centerBlank);
    appdata.settings['enableTapToTurnPages'] = true;
    final rtlMode = mode == 'galleryRightToLeft';
    final legacyNext = rtlMode ? leftBlank : rightBlank;
    final legacyPrev = rtlMode ? rightBlank : leftBlank;
    await tap(legacyNext);
    expect(reader.page, 2);
    await tap(legacyPrev);
    expect(reader.page, 1);
    appdata.settings['reverseTapToTurnPages'] = true;
    await tap(legacyPrev);
    expect(reader.page, 2);

    // Legacy edge configuration has priority over reversal. Top wins a
    // corner, but its 'none' means fall back to the left edge, not no-op.
    appdata.settings['enableCustomTapZones'] = true;
    appdata.settings['tapZoneTop'] = 'prev';
    appdata.settings['tapZoneLeft'] = 'next';
    const topLeft = Offset(60, 100);
    await tap(topLeft);
    expect(reader.page, 1);
    appdata.settings['tapZoneTop'] = 'none';
    await tap(topLeft);
    expect(reader.page, 2);
    appdata.settings['tapZoneLeft'] = 'none';
    await tap(topLeft);
    expect(scaffold.isOpen, isTrue);
    expect(reader.page, 2);
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  Future<void> checkGridComments(WidgetTester tester) async {
    final preset = TapGridProfile.antiAccidental();
    final custom = preset
        .withAction(3, TapGridAction.prev)!
        .withAction(5, TapGridAction.next)!;
    final reader = await open(
      tester,
      'galleryLeftToRight',
      tapToTurn: false,
      profile: custom,
    );
    final dynamic scaffold = scaffoldOf(tester);
    for (var i = 0; i < _pages; i++) {
      await tester.tapAt(rightBlank);
      await tester.pumpAndSettle();
    }
    expect(reader.isOnChapterCommentsPage, isTrue);
    await tester.tapAt(centerBlank);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);

    setGrid(preset);
    await openToolbar(tester);
    await tester.tapAt(leftBlank);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isTrue);
    expect(reader.isOnChapterCommentsPage, isTrue);
    await tester.tapAt(centerBlank);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);
    expect(reader.isOnChapterCommentsPage, isTrue);

    setGrid(custom);
    await tester.tapAt(leftBlank);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (1, _pages));
    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    expect(reader.isOnChapterCommentsPage, isTrue);
    await tester.tapAt(rightBlank);
    await tester.pumpAndSettle();
    expect((reader.chapter, reader.page), (2, 1));
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  Future<void> checkGridContinuous(WidgetTester tester) async {
    final reader = await open(
      tester,
      'continuousTopToBottom',
      comments: false,
      tapToTurn: false,
      profile: TapGridProfile.antiAccidental(),
      viewport: const Size(700, 900),
      inset: const EdgeInsets.only(left: 210, top: 100),
    );
    final dynamic scaffold = scaffoldOf(tester);
    final scroll = tester
        .widget<CustomScrollView>(find.byType(CustomScrollView).first)
        .controller!;
    final detector = find.byWidgetPredicate(
      (widget) => widget.runtimeType.toString() == '_ReaderGestureDetector',
    );
    final rect = tester.getRect(detector);
    final left = Offset(rect.left + rect.width / 6, rect.center.dy);
    expect(left.dx, greaterThan(700 / 3));
    expect(left.dx, lessThan(1400 / 3));
    await tester.tapAt(left);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);
    expect(reader.page, 1);
    final initial = scroll.offset;
    // The real scroll recognizer competes with tap recognition. A swipe from
    // the center toolbar cell must scroll, not activate the toolbar.
    await tester.dragFrom(rect.center, const Offset(0, -240));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(scroll.offset, greaterThan(initial));
    expect(scaffold.isOpen, isFalse);

    // A real tap in the toolbar cell while the scroll activity is underway
    // must not activate the toolbar, even if the tap interrupts scrolling.
    unawaited(
      scroll.animateTo(
        scroll.offset + 240,
        duration: const Duration(seconds: 1),
        curve: Curves.linear,
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 350));
    expect(scroll.position.isScrollingNotifier.value, isTrue);
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect(scaffold.isOpen, isFalse);

    // The center of the actual viewport is not the center of the whole screen.
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isTrue);
    await tester.tapAt(rect.center);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);

    tester.view.physicalSize = const Size(900, 700);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    final resized = tester.getRect(detector);
    expect(resized.size, isNot(rect.size));
    await tester.tapAt(
      Offset(resized.left + resized.width / 6, resized.center.dy),
    );
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);
    await tester.tapAt(resized.center);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isTrue);
    await tester.tapAt(resized.center);
    await tester.pumpAndSettle();
    expect(scaffold.isOpen, isFalse);

    // The custom actions also turn in the vertical continuous reader while
    // the old tap-to-turn switch remains off. Start at the first image.
    scroll.jumpTo(scroll.position.minScrollExtent);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect((reader.chapter, reader.page), (1, 1));
    setGrid(
      TapGridProfile.antiAccidental()
          .withAction(3, TapGridAction.next)!
          .withAction(5, TapGridAction.prev)!,
    );
    final resizedLeft = Offset(
      resized.left + resized.width / 6,
      resized.center.dy,
    );
    final resizedRight = Offset(
      resized.right - resized.width / 6,
      resized.center.dy,
    );
    await tester.tapAt(resizedLeft);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect((reader.chapter, reader.page), (1, 2));
    expect(scaffold.isOpen, isFalse);
    await tester.tapAt(resizedRight);
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 400));
    expect((reader.chapter, reader.page), (1, 1));
    expect(scaffold.isOpen, isFalse);
    expect(tester.takeException(), isNull);
    await close(tester);
  }

  // One test body: history writes don't settle across separate tests here.
  testWidgets('chapter comments page turns and taps', (tester) async {
    await checkTurnBackOntoComments(tester);
    await checkGalleryCommentsTaps(tester);
    await checkContinuousCommentsTaps(tester);
    await checkGridGallery(tester, 'galleryLeftToRight');
    await checkGridGallery(tester, 'galleryRightToLeft');
    await checkGridComments(tester);
    await checkGridContinuous(tester);
  });
}
