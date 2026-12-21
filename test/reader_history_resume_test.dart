// Exercise real reader requests and persisted progress across directory changes.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart' show OverlayWidget;
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/image_translation/pre_translation_tasks.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const memoryChannel = MethodChannel('flutter_memory_info');
  const sourceKey = 'reader_resume_test';
  const comicId = 'synthetic-comic';
  const original = ComicChapters({
    'A': 'Chapter A',
    'B': 'Chapter B',
    'C': 'Chapter C',
    'D': 'Chapter D',
  });
  ComicChapters? chapters = original;
  late Directory temp;
  late ComicSource source;
  late ui.Image pixels;
  late List<int> imageBytes;
  int detailLoads = 0;
  bool? chaptersComplete;
  String? failChapter;
  String? waitingChapter;
  Completer<Res<List<String>>>? pendingPages;
  final requestedChapters = <String?>[];
  Completer<Res<ComicDetails>>? pendingDetails;

  ComicDetails details() => ComicDetails.fromJson({
    'title': 'Issue 408 synthetic comic',
    'cover': '',
    'tags': <String, List<String>>{},
    'chapters': chapters?.toJson(),
    'chaptersComplete': chaptersComplete,
    'sourceKey': sourceKey,
    'comicId': comicId,
  });

  List<String> pages(String? chapter) => [
    for (var i = 1; i <= 5; i++) 'file://issue-408-$chapter-$i.png',
  ];

  setUpAll(() async {
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('venerax-reader-resume-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    App.isInitialized = true;
    debugDefaultTargetPlatformOverride = null;
    source = ComicSource(
      'Issue 408 synthetic source',
      sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (id) async {
        detailLoads++;
        return pendingDetails != null
            ? await pendingDetails!.future
            : Res(details());
      },
      null,
      (id, chapter) async {
        requestedChapters.add(chapter);
        if (pendingPages != null && chapter == waitingChapter) {
          return pendingPages!.future;
        }
        if (failChapter != null && chapter == failChapter) {
          return const Res.error('Page load failed');
        }
        return Res(pages(chapter));
      },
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
    pixels = await createTestImage(width: 300, height: 450);
    imageBytes = (await pixels.toByteData(
      format: ui.ImageByteFormat.png,
    ))!.buffer.asUint8List();
    for (final entry in <String, dynamic>{
      'language': 'en-US',
      'showChapterComments': false,
      'enableClockAndBatteryInfoInReader': false,
      'enableTurnPageByVolumeKey': false,
      'autoRemoveFromReadLater': false,
      'enablePageAnimation': false,
      'preloadImageCount': 0,
      'enableContinuousChapterReading': true,
    }.entries) {
      appdata.settings[entry.key] = entry.value;
    }
  });

  setUp(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      (call) async =>
          call.method == 'getFreePhysicalMemorySize' ? 4 << 30 : null,
    );
    chapters = original;
    chaptersComplete = null;
    detailLoads = 0;
    failChapter = null;
    waitingChapter = null;
    pendingPages = null;
    pendingDetails = null;
    appdata.settings['readerMode'] = 'galleryLeftToRight';
    ComicDetailsCache().close();
    final cacheDb = openSqliteDatabase('${App.dataPath}/details_cache.db');
    try {
      cacheDb.execute('DELETE FROM details_cache');
    } finally {
      cacheDb.dispose();
    }
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      null,
    );
  });

  tearDownAll(() async {
    ComicDetailsCache().close();
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    App.domain.close();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    JsEngine().dispose();
    ComicSourceManager().remove(sourceKey);
    App.isInitialized = false;
    pixels.dispose();
    debugDefaultTargetPlatformOverride = null;
    Log.isMuted = false;
    final parent = Directory.systemTemp.absolute.path;
    if (!temp.absolute.path.startsWith('$parent${Platform.pathSeparator}')) {
      throw StateError('Diagnostic directory must remain inside system temp');
    }
    await temp.delete(recursive: true);
  });

  Future<void> pumpIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }

  void cachePages() {
    PaintingBinding.instance.imageCache.putIfAbsent(
      const CachedImageProvider('', sourceKey: sourceKey, cid: comicId),
      () => OneFrameImageStreamCompleter(
        Future.value(ImageInfo(image: pixels.clone())),
      ),
    );
    for (final chapter in <String?>['A', 'B', 'C', 'D', 'X', null]) {
      final images = pages(chapter);
      for (var i = 0; i < images.length; i++) {
        for (final resize in [false, true]) {
          PaintingBinding.instance.imageCache.putIfAbsent(
            ReaderImageProvider(
              images[i],
              sourceKey,
              comicId,
              chapter ?? '0',
              i + 1,
              enableResize: resize,
            ),
            () => OneFrameImageStreamCompleter(
              Future.value(ImageInfo(image: pixels.clone())),
            ),
          );
        }
      }
    }
  }

  Future<dynamic> waitReader(WidgetTester tester) async {
    for (var i = 0; i < 100; i++) {
      await pumpIo(tester);
      if (find.byType(Reader).evaluate().isNotEmpty) {
        final dynamic state = tester.state(find.byType(Reader));
        if (!state.isLoading && state.images != null) {
          expect(state.images.length, 5);
          expect(tester.takeException(), isNull);
          return state;
        }
      }
    }
    throw StateError('Reader did not load; requests=$requestedChapters');
  }

  Future<void> mount(WidgetTester tester, Widget child) async {
    cachePages();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        builder: (context, child) => Material(child: OverlayWidget(child!)),
        home: Scaffold(body: child),
      ),
    );
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 100 && !ready(); i++) {
      await pumpIo(tester);
    }
    expect(ready(), isTrue);
    expect(tester.takeException(), isNull);
  }

  History savedHistory() {
    HistoryManager().cachedHistories.clear();
    return HistoryManager().find(comicId, ComicType(source.intKey))!;
  }

  List<Object?> progress(History value) => [
    value.chapterId,
    value.ep,
    value.group,
    value.page,
    value.maxPage,
    value.time.millisecondsSinceEpoch,
    value.readEpisode.toList(),
  ];

  Future<dynamic> openDetails(WidgetTester tester) async {
    await mount(tester, const ComicPage(id: comicId, sourceKey: sourceKey));
    await waitUntil(tester, () => find.text('Continue').evaluate().isNotEmpty);
    return tester.state(find.byType(ComicPage));
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    Future<void> drain(Future<void> Function() work) async {
      var done = false;
      Object? error;
      await tester.runAsync(() async {
        unawaited(
          work().then(
            (_) => done = true,
            onError: (Object e) {
              error = e;
              done = true;
            },
          ),
        );
      });
      for (var i = 0; i < 500 && !done; i++) {
        await pumpIo(tester);
      }
      expect(error, isNull);
      expect(
        done,
        isTrue,
        reason: 'All history writes must finish before reopening',
      );
    }

    await tester.pump(const Duration(minutes: 2));
    await drain(() => DatabaseGateway.instance.runExclusive(() async {}));
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  Future<void> saveOriginal(WidgetTester tester, ComicChapters before) async {
    HistoryManager().remove(comicId, ComicType(source.intKey));
    requestedChapters.clear();
    chapters = before;
    pendingDetails = null;
    final history = History.fromModel(model: details(), ep: 0, page: 0);
    await mount(
      tester,
      Reader(
        type: ComicType(source.intKey),
        cid: comicId,
        name: details().title,
        chapters: before,
        history: history,
        initialChapter: 2,
        initialPage: 3,
        author: '',
        tags: const [],
      ),
    );
    final dynamic reader = await waitReader(tester);
    expect(reader.eid, 'B');
    expect(reader.page, 3);
    await close(tester);
    HistoryManager().cachedHistories.clear();
    final saved = HistoryManager().find(comicId, ComicType(source.intKey))!;
    expect(saved.chapterId, 'B');
    expect(saved.page, 3);
    expect(saved.ep, before.isGrouped ? 1 : 2);
    expect(saved.group, before.isGrouped ? 2 : null);
    expect(
      const ComicStateRepository().load(sourceKey, comicId).history?.page,
      3,
    );
    requestedChapters.clear();
  }

  testWidgets('pre-translation stays compact at rest without moving history', (
    tester,
  ) async {
    final manager = PreTranslationTaskManager.instance;
    final chapter = PreTranslationChapter(
      eid: 'B',
      title: 'Chapter B',
      total: 100,
      done: 9,
    );
    final task = PreTranslationTask(
      id: 'progress',
      cid: comicId,
      sourceKey: sourceKey,
      comicType: ComicType(source.intKey),
      title: details().title,
      chapters: [chapter],
      createdAt: DateTime(2026),
    );
    const enabled = 'imageTranslationEnabledComics';
    appdata.implicitData[enabled] = {'$comicId@$sourceKey': true};
    appdata.settings['language'] = 'zh-CN';
    manager.currentTasks.add(task);
    addTearDown(() {
      manager.currentTasks.remove(task);
      appdata.implicitData.remove(enabled);
      appdata.settings['language'] = 'en-US';
      tester.view.reset();
    });
    HistoryManager().addHistory(
      History.fromModel(model: details(), ep: 2, page: 3, chapterId: 'B'),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(650, 950);
    try {
      await mount(tester, const ComicPage(id: comicId, sourceKey: sourceKey));
      await waitUntil(tester, () => find.text('翻译中 9%').evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      final action = find.widgetWithIcon(InkWell, Icons.translate_rounded);
      final summary = find.textContaining('上次阅读');
      final favorite = find.widgetWithText(InkWell, '收藏');
      // Fit the first row exactly, regardless of the test font.
      final inset = tester.getTopLeft(favorite).dx;
      final width = tester.getTopRight(action).dx + inset;
      tester.view.physicalSize = Size(width.ceilToDouble(), 950);
      await tester.pumpAndSettle();
      final button = tester.getRect(action);
      final reading = tester.getTopLeft(summary);
      expect(button.top, tester.getTopLeft(favorite).dy);

      Future<void> checkProgress(String label) async {
        manager.notifyListeners();
        await tester.pump();
        expect(tester.getSemantics(action).label, label);
        expect(tester.getTopLeft(summary), reading);
        expect(tester.getRect(action), button);
      }

      for (final done in [10, 99, 100, 9, 0]) {
        chapter.done = done;
        await checkProgress('翻译中 $done%');
      }
      chapter.total = 0;
      await checkProgress('翻译中');

      manager.currentTasks.remove(task);
      manager.notifyListeners();
      await tester.pump();
      final idle = tester.getRect(action);
      expect(tester.getSemantics(action).label, '预翻译');
      expect(tester.getTopLeft(summary), reading);
      expect(idle.topLeft, button.topLeft);
      final padding =
          tester.getTopRight(favorite).dx -
          tester.getTopRight(find.text('收藏')).dx;
      expect(idle.right - tester.getTopRight(find.text('预翻译')).dx, padding);
      expect(
        tester.getTopLeft(find.byIcon(Icons.translate_rounded)).dx - idle.left,
        padding,
      );

      // Just below the wrap threshold, starting a task must not add a row.
      tester.view.physicalSize = Size(width.ceilToDouble() - 1, 950);
      await tester.pumpAndSettle();
      final wrapped = tester.getTopLeft(action);
      final wrappedReading = tester.getTopLeft(summary);
      expect(wrapped.dy, greaterThan(tester.getTopLeft(favorite).dy));
      chapter.total = 100;
      manager.currentTasks.add(task);
      manager.notifyListeners();
      await tester.pump();
      expect(tester.getTopLeft(action), wrapped);
      expect(tester.getTopLeft(summary), wrappedReading);
    } finally {
      await close(tester);
    }
  });

  final cases = <({String name, ComicChapters before, ComicChapters after})>[
    (name: 'unchanged', before: original, after: original),
    (
      name: 'append',
      before: original,
      after: const ComicChapters({
        'A': 'Chapter A',
        'B': 'Chapter B',
        'C': 'Chapter C',
        'D': 'Chapter D',
        'X': 'Extra',
      }),
    ),
    (
      name: 'insert before saved chapter',
      before: original,
      after: const ComicChapters({
        'X': 'Extra',
        'A': 'Chapter A',
        'B': 'Chapter B',
        'C': 'Chapter C',
        'D': 'Chapter D',
      }),
    ),
    (
      name: 'reverse',
      before: original,
      after: const ComicChapters({
        'D': 'Chapter D',
        'C': 'Chapter C',
        'B': 'Chapter B',
        'A': 'Chapter A',
      }),
    ),
    (
      name: 'group reorder',
      before: const ComicChapters.grouped({
        'First': {'A': 'Chapter A'},
        'Second': {'B': 'Chapter B', 'C': 'Chapter C'},
      }),
      after: const ComicChapters.grouped({
        'Second': {'B': 'Chapter B', 'C': 'Chapter C'},
        'First': {'A': 'Chapter A'},
      }),
    ),
  ];
  for (final scenario in cases) {
    testWidgets('resume ${scenario.name} must reopen saved chapter B', (
      tester,
    ) async {
      try {
        await saveOriginal(tester, scenario.before);
        chapters = scenario.after;
        await mount(
          tester,
          const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
        );
        final dynamic reader = await waitReader(tester);
        expect(requestedChapters.first, 'B');
        expect(reader.eid, 'B');
        expect(reader.page, 3);
      } finally {
        await close(tester);
      }
    });
  }

  testWidgets(
    'continue while uncached detail chapters are pending must reopen B',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        pendingDetails = Completer<Res<ComicDetails>>();
        await mount(tester, const ComicPage(id: comicId, sourceKey: sourceKey));
        for (
          var i = 0;
          i < 60 && find.text('Continue').evaluate().isEmpty;
          i++
        ) {
          await pumpIo(tester);
        }
        expect(find.text('Continue'), findsOneWidget);
        final dynamic detail = tester.state(find.byType(ComicPage));
        expect(detail.comic.chapters, isNull);
        await tester.tap(find.text('Continue'));
        await pumpIo(tester);
        detail.continueRead();
        await pumpIo(tester);
        expect(find.byType(Reader), findsNothing);
        expect(requestedChapters, isEmpty);
        expect(detailLoads, 1);
        pendingDetails!.complete(Res(details()));
        final dynamic reader = await waitReader(tester);
        expect(requestedChapters.first, 'B');
        expect(reader.page, 3);
      } finally {
        await close(tester);
        if (pendingDetails?.isCompleted == false) {
          pendingDetails!.complete(Res(details()));
        }
        pendingDetails = null;
        await pumpIo(tester);
      }
    },
  );

  testWidgets('continue after detail chapters load must reopen B', (
    tester,
  ) async {
    try {
      await saveOriginal(tester, original);
      await mount(tester, const ComicPage(id: comicId, sourceKey: sourceKey));
      for (var i = 0; i < 100; i++) {
        await pumpIo(tester);
        final dynamic detail = tester.state(find.byType(ComicPage));
        if (detail.data?.chapters != null && !detail.isDetailsLoading) break;
      }
      final dynamic detail = tester.state(find.byType(ComicPage));
      expect(detail.comic.chapters?.ids.toList(), ['A', 'B', 'C', 'D']);
      expect(detail.isDetailsLoading, isFalse);
      await tester.tap(find.text('Continue'));
      final dynamic reader = await waitReader(tester);
      expect(requestedChapters.first, 'B');
      expect(reader.page, 3);
    } finally {
      await close(tester);
    }
  });

  testWidgets(
    'failed chapter jump and reselecting old chapter preserve progress until loaded',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        await mount(
          tester,
          const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
        );
        final dynamic reader = await waitReader(tester);
        final before = progress(reader.history as History);
        failChapter = 'C';
        expect(reader.toChapter(3), isTrue);
        expect(progress(reader.history as History), before);
        await waitUntil(
          tester,
          () => find.text('Page load failed').evaluate().isNotEmpty,
        );
        expect(progress(reader.history as History), before);
        waitingChapter = 'B';
        pendingPages = Completer<Res<List<String>>>();
        expect(reader.toChapter(2), isTrue);
        expect(progress(reader.history as History), before);
        await pumpIo(tester);
        await close(tester);
        expect(progress(savedHistory()), before);
      } finally {
        pendingPages?.complete(Res(pages('B')));
        pendingPages = null;
        await close(tester);
      }
    },
  );

  testWidgets('retry returning incomplete details cannot open a chapter', (
    tester,
  ) async {
    try {
      await saveOriginal(tester, original);
      final before = progress(savedHistory());
      chapters = const ComicChapters({'A': 'Chapter A', 'C': 'Chapter C'});
      final dynamic detail = await openDetails(tester);
      await waitUntil(
        tester,
        () => !detail.isDetailsLoading && detail.hasReadableDetails,
      );
      detail.continueRead();
      await waitUntil(
        tester,
        () => find.text(historyChapterUnavailableMessage).evaluate().isNotEmpty,
      );
      chapters = original;
      chaptersComplete = false;
      await tester.tap(find.text('Retry'));
      await waitUntil(tester, () => !detail.isOpeningReader);
      expect(requestedChapters, isEmpty);
      expect(find.byType(Reader), findsNothing);
      await close(tester);
      expect(progress(savedHistory()), before);
    } finally {
      await close(tester);
    }
  });

  testWidgets(
    'failed same-chapter reload cannot save subsequent page changes',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        await mount(
          tester,
          const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
        );
        final dynamic reader = await waitReader(tester);
        final before = progress(reader.history as History);
        failChapter = 'B';
        expect(reader.toChapter(2), isTrue);
        await waitUntil(
          tester,
          () => find.text('Page load failed').evaluate().isNotEmpty,
        );
        reader.page = 2;
        expect(progress(reader.history as History), before);
        await close(tester);
        expect(progress(savedHistory()), before);
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets(
    'leaving mounted details while waiting for complete chapters never navigates',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        chaptersComplete = false;
        final dynamic detail = await openDetails(tester);
        await waitUntil(
          tester,
          () => !detail.isDetailsLoading && detail.hasReadableDetails,
        );
        pendingDetails = Completer<Res<ComicDetails>>();
        detail.continueRead();
        await pumpIo(tester);
        unawaited(
          App.rootNavigatorKey.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => const Scaffold(body: Text('Other page')),
            ),
          ),
        );
        await tester.pumpAndSettle();
        chaptersComplete = true;
        pendingDetails!.complete(Res(details()));
        await waitUntil(tester, () => !detail.isOpeningReader);
        expect(find.text('Other page'), findsOneWidget);
        expect(requestedChapters, isEmpty);
        expect(find.byType(Reader), findsNothing);
      } finally {
        if (pendingDetails?.isCompleted == false) {
          pendingDetails!.complete(Res(details()));
        }
        pendingDetails = null;
        await close(tester);
      }
    },
  );

  for (final invalid in <({String name, ComicChapters? value})>[
    (
      name: 'missing',
      value: const ComicChapters({'A': 'Chapter A', 'C': 'Chapter C'}),
    ),
    (
      name: 'ambiguous',
      value: const ComicChapters.grouped({
        'One': {'B': 'Chapter B'},
        'Two': {'B': 'Other B'},
      }),
    ),
    (name: 'removed directory', value: null),
    (name: 'empty', value: const ComicChapters({})),
  ]) {
    testWidgets(
      '${invalid.name} saved chapter keeps hidden history without a page request',
      (tester) async {
        try {
          await saveOriginal(tester, original);
          HistoryManager().hide(comicId, ComicType(source.intKey));
          final before = progress(savedHistory());
          chapters = invalid.value;
          await mount(
            tester,
            const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
          );
          await waitUntil(
            tester,
            () => find
                .text(historyChapterUnavailableMessage)
                .evaluate()
                .isNotEmpty,
          );
          expect(find.text('Select chapters'), findsOneWidget);
          expect(requestedChapters, isEmpty);
          expect(find.byType(Reader), findsNothing);
          await close(tester);
          expect(progress(savedHistory()), before);
          expect(
            HistoryManager().getAll().where((h) => h.id == comicId),
            isEmpty,
          );
        } finally {
          await close(tester);
        }
      },
    );
  }

  testWidgets(
    'legacy history resumes original position and gains ID only after loading',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final legacy = savedHistory()..chapterId = null;
        HistoryManager().addHistory(legacy);
        waitingChapter = 'B';
        pendingPages = Completer<Res<List<String>>>();
        await mount(
          tester,
          const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
        );
        await waitUntil(tester, () => requestedChapters.contains('B'));
        expect(savedHistory().chapterId, isNull);
        expect(savedHistory().page, 3);
        pendingPages!.complete(Res(pages('B')));
        final dynamic reader = await waitReader(tester);
        expect(reader.page, 3);
        await close(tester);
        expect(savedHistory().chapterId, 'B');
        expect(savedHistory().page, 3);
      } finally {
        if (pendingPages?.isCompleted == false) {
          pendingPages!.complete(Res(pages('B')));
        }
        pendingPages = null;
        await close(tester);
      }
    },
  );

  for (final page in <int?>[null, 4]) {
    testWidgets(
      'explicit chapter ignores history group and honors page $page',
      (tester) async {
        try {
          await saveOriginal(
            tester,
            const ComicChapters.grouped({
              'First': {'A': 'Chapter A'},
              'Second': {'B': 'Chapter B', 'C': 'Chapter C'},
            }),
          );
          await mount(
            tester,
            ReaderWithLoading(
              id: comicId,
              sourceKey: sourceKey,
              initialEp: 3,
              initialPage: page,
            ),
          );
          final dynamic reader = await waitReader(tester);
          expect(requestedChapters.first, 'C');
          expect(reader.eid, 'C');
          expect(reader.page, page ?? 1);
          await close(tester);
          expect(savedHistory().chapterId, 'C');
          expect(savedHistory().group, 2);
          expect(savedHistory().ep, 2);
        } finally {
          await close(tester);
        }
      },
    );
  }

  testWidgets(
    'chapterless comic legitimately requests null and preserves page',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final legacy = savedHistory()
          ..chapterId = null
          ..ep = 1;
        HistoryManager().addHistory(legacy);
        chapters = null;
        await mount(
          tester,
          const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
        );
        final dynamic reader = await waitReader(tester);
        expect(requestedChapters, [null]);
        expect(reader.page, 3);
        await close(tester);
        expect(savedHistory().chapterId, isNull);
        expect(savedHistory().page, 3);
      } finally {
        await close(tester);
      }
    },
  );

  for (final explicit in [false, true]) {
    testWidgets(
      '${explicit ? 'explicit' : 'automatic'} empty directory never requests a null chapter',
      (tester) async {
        try {
          await saveOriginal(tester, original);
          final before = progress(savedHistory());
          chapters = const ComicChapters({});
          await mount(
            tester,
            ReaderWithLoading(
              id: comicId,
              sourceKey: sourceKey,
              initialEp: explicit ? 1 : null,
            ),
          );
          await waitUntil(
            tester,
            () => find
                .text(historyChapterUnavailableMessage)
                .evaluate()
                .isNotEmpty,
          );
          expect(requestedChapters, isEmpty);
          expect(progress(savedHistory()), before);
        } finally {
          await close(tester);
        }
      },
    );
  }

  testWidgets('incomplete network directory refuses automatic resume', (
    tester,
  ) async {
    try {
      await saveOriginal(tester, original);
      final before = progress(savedHistory());
      chaptersComplete = false;
      await mount(
        tester,
        const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
      );
      await waitUntil(
        tester,
        () => find.text(historyChapterUnavailableMessage).evaluate().isNotEmpty,
      );
      expect(requestedChapters, isEmpty);
      expect(progress(savedHistory()), before);
    } finally {
      await close(tester);
    }
  });

  testWidgets(
    'failed details keep progress and subsequent continue retries successfully',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final before = progress(savedHistory());
        pendingDetails = Completer<Res<ComicDetails>>();
        final dynamic detail = await openDetails(tester);
        detail.continueRead();
        await pumpIo(tester);
        pendingDetails!.complete(const Res.error('Details failed'));
        await waitUntil(tester, () => !detail.isOpeningReader);
        expect(find.byType(Reader), findsNothing);
        expect(requestedChapters, isEmpty);
        expect(progress(savedHistory()), before);
        pendingDetails = null;
        detail.continueRead();
        final dynamic reader = await waitReader(tester);
        expect(reader.eid, 'B');
        expect(reader.page, 3);
        expect(
          detailLoads,
          4,
          reason:
              'The existing detail loader retries failed requests three times',
        );
      } finally {
        if (pendingDetails?.isCompleted == false) {
          pendingDetails!.complete(Res(details()));
        }
        pendingDetails = null;
        await close(tester);
      }
    },
  );

  testWidgets(
    'disposed details never navigate when its pending request completes',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final before = progress(savedHistory());
        pendingDetails = Completer<Res<ComicDetails>>();
        final dynamic detail = await openDetails(tester);
        detail.continueRead();
        await pumpIo(tester);
        await close(tester);
        pendingDetails!.complete(Res(details()));
        await pumpIo(tester);
        expect(requestedChapters, isEmpty);
        expect(progress(savedHistory()), before);
      } finally {
        if (pendingDetails?.isCompleted == false) {
          pendingDetails!.complete(Res(details()));
        }
        pendingDetails = null;
        await close(tester);
      }
    },
  );

  testWidgets(
    'complete cache resumes immediately while its refresh is pending',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        ComicDetailsCache().update(sourceKey, comicId, details());
        pendingDetails = Completer<Res<ComicDetails>>();
        final dynamic detail = await openDetails(tester);
        detail.continueRead();
        final dynamic reader = await waitReader(tester);
        expect(pendingDetails!.isCompleted, isFalse);
        expect(detailLoads, 1);
        expect(reader.eid, 'B');
        expect(reader.page, 3);
      } finally {
        await close(tester);
        if (pendingDetails?.isCompleted == false) {
          pendingDetails!.complete(Res(details()));
        }
        pendingDetails = null;
        await pumpIo(tester);
      }
    },
  );

  testWidgets(
    'missing chapter recovery reveals chapter list and selection starts on page one',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        chapters = const ComicChapters({'A': 'Chapter A', 'C': 'Chapter C'});
        final dynamic detail = await openDetails(tester);
        await waitUntil(
          tester,
          () => !detail.isDetailsLoading && detail.hasReadableDetails,
        );
        detail.continueRead();
        await waitUntil(
          tester,
          () =>
              find.text(historyChapterUnavailableMessage).evaluate().isNotEmpty,
        );
        await tester.tap(find.text('Select chapters'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Chapter A').hitTestable(), findsOneWidget);
        await tester.tap(find.text('Chapter A').hitTestable());
        final dynamic reader = await waitReader(tester);
        expect(reader.eid, 'A');
        expect(reader.page, 1);
        await close(tester);
        expect(savedHistory().chapterId, 'A');
        expect(savedHistory().page, 1);
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets(
    'start explicitly opens first chapter while saved ID points elsewhere',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final dynamic detail = await openDetails(tester);
        await waitUntil(
          tester,
          () => !detail.isDetailsLoading && detail.hasReadableDetails,
        );
        await tester.tap(find.text('Start'));
        final dynamic reader = await waitReader(tester);
        expect(reader.eid, 'A');
        expect(reader.page, 1);
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets(
    'local read with a missing saved chapter opens selection and keeps progress',
    (tester) async {
      try {
        await saveOriginal(tester, original);
        final before = progress(savedHistory());
        chapters = const ComicChapters({'A': 'Chapter A', 'C': 'Chapter C'});
        final local = LocalComic(
          id: comicId,
          title: details().title,
          subtitle: '',
          tags: const [],
          directory: '${temp.path}/missing-local',
          chapters: chapters,
          cover: '',
          comicType: ComicType(source.intKey),
          downloadedChapters: const ['A', 'C'],
          createdAt: DateTime(2026, 12, 8),
        );
        await mount(
          tester,
          TextButton(onPressed: local.read, child: const Text('Read local')),
        );
        await tester.tap(find.text('Read local'));
        await waitUntil(
          tester,
          () => find.byType(ComicPage).evaluate().isNotEmpty,
        );
        expect(find.byType(Reader), findsNothing);
        expect(requestedChapters, isEmpty);
        expect(find.text(historyChapterUnavailableMessage), findsOneWidget);
        await close(tester);
        expect(progress(savedHistory()), before);
      } finally {
        await close(tester);
      }
    },
  );

  for (final mode in [
    'galleryLeftToRight',
    'continuousTopToBottom',
    'continuousLeftToRight',
    'continuousRightToLeft',
  ]) {
    testWidgets(
      '$mode saves a successful jump and immediate page exit then resumes it',
      (tester) async {
        try {
          await saveOriginal(tester, original);
          appdata.settings['readerMode'] = mode;
          await mount(
            tester,
            const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
          );
          final dynamic reader = await waitReader(tester);
          await tester.pumpAndSettle();
          final continuous = find.byWidgetPredicate(
            (w) => w.runtimeType.toString() == '_ContinuousMode',
          );
          final continuousState = mode.startsWith('continuous')
              ? tester.state(continuous)
              : null;
          expect(reader.toChapter(3), isTrue);
          await waitUntil(
            tester,
            () =>
                !reader.isLoading &&
                reader.eid == 'C' &&
                (reader.history as History).chapterId == 'C',
          );
          await tester.pumpAndSettle();
          if (continuousState != null) {
            expect(tester.state(continuous), same(continuousState));
          }
          expect(reader.toPage(2), isTrue);
          await tester.pumpAndSettle();
          await close(tester);
          expect(savedHistory().chapterId, 'C');
          expect(savedHistory().page, 2);
          requestedChapters.clear();
          await mount(
            tester,
            const ReaderWithLoading(id: comicId, sourceKey: sourceKey),
          );
          final dynamic resumed = await waitReader(tester);
          expect(resumed.eid, 'C');
          expect(resumed.page, 2);
        } finally {
          await close(tester);
        }
      },
    );
  }

  for (final mode in ['galleryLeftToRight', 'continuousTopToBottom']) {
    testWidgets(
      '$mode local files follow chapter ID when equal-sized directories reorder',
      (tester) async {
        LocalComic? downloaded;
        try {
          await saveOriginal(tester, original);
          final directory = Directory('${temp.path}/download-$mode');
          downloaded = LocalComic(
            id: comicId,
            title: details().title,
            subtitle: '',
            tags: const [],
            directory: directory.path,
            chapters: original,
            cover: '',
            comicType: ComicType(source.intKey),
            downloadedChapters: const ['A', 'B', 'C', 'D'],
            createdAt: DateTime(2026, 12, 8),
          );
          await tester.runAsync(() async {
            for (final id in original.ids) {
              final folder = Directory(downloaded!.chapterDirectory(id));
              await folder.create(recursive: true);
              for (var page = 1; page <= 5; page++) {
                await File('${folder.path}/$page.png').writeAsBytes(imageBytes);
              }
            }
            await LocalManager().add(downloaded!);
          });
          for (final id in original.ids) {
            final files = (await tester.runAsync(
              () => LocalManager().getImagesForComic(downloaded!, id),
            ))!;
            for (var i = 0; i < files.length; i++) {
              for (final resize in [false, true]) {
                PaintingBinding.instance.imageCache.putIfAbsent(
                  ReaderImageProvider(
                    files[i],
                    sourceKey,
                    comicId,
                    id,
                    i + 1,
                    enableResize: resize,
                  ),
                  () => OneFrameImageStreamCompleter(
                    Future.value(ImageInfo(image: pixels.clone())),
                  ),
                );
              }
            }
          }
          chapters = const ComicChapters({
            'D': 'Chapter D',
            'C': 'Chapter C',
            'B': 'Chapter B',
            'A': 'Chapter A',
          });
          appdata.settings['readerMode'] = mode;
          await mount(
            tester,
            Reader(
              type: ComicType(source.intKey),
              cid: comicId,
              name: details().title,
              chapters: chapters,
              history: savedHistory(),
              initialChapter: 3,
              initialPage: 3,
              author: '',
              tags: const [],
            ),
          );
          final dynamic reader = await waitReader(tester);
          await tester.pumpAndSettle();
          expect(reader.eid, 'B');
          expect(reader.page, 3);
          expect(
            (reader.images as List<String>).map(
              (path) => path.replaceAll('\\', '/'),
            ),
            [
              for (var i = 1; i <= 5; i++)
                'file://${downloaded.chapterDirectory('B')}/$i.png'.replaceAll(
                  '\\',
                  '/',
                ),
            ],
          );
          expect(requestedChapters, isEmpty);
          if (mode.startsWith('continuous')) {
            final continuous = find.byWidgetPredicate(
              (w) => w.runtimeType.toString() == '_ContinuousMode',
            );
            final dynamic continuousState = tester.state(continuous);
            await waitUntil(
              tester,
              () => continuousState.jumpToChapter(2) as bool,
            );
            await waitUntil(
              tester,
              () => reader.eid == 'C' && !reader.isLoading,
            );
            expect(tester.state(continuous), same(continuousState));
            expect(
              (reader.images as List<String>).first.replaceAll('\\', '/'),
              'file://${downloaded.chapterDirectory('C')}/1.png'.replaceAll(
                '\\',
                '/',
              ),
            );
            expect(requestedChapters, isEmpty);
          }
        } finally {
          await close(tester);
          if (downloaded != null) LocalManager().deleteComic(downloaded, false);
        }
      },
    );
  }
}
