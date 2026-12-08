import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_provider/reader_image.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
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
  const remoteKey = 'translation_history_test';
  late Directory temp;
  late ComicSource source;
  late ui.Image pixels;
  late List<int> imageBytes;
  var sequence = 0;
  late String comicId;
  late String sourceKey;
  ComicChapters? chapters;
  bool? chaptersComplete;
  var failDetails = false;
  var detailLoads = 0;
  Completer<Res<ComicDetails>>? pendingDetails;
  final requestedChapters = <String?>[];

  ComicType getType() => ComicType.fromKey(sourceKey);

  ComicDetails details() => ComicDetails.fromJson({
    'title': 'Translation history comic',
    'cover': '',
    'tags': <String, List<String>>{},
    'chapters': chapters?.toJson(),
    'chaptersComplete': chaptersComplete,
    'sourceKey': sourceKey,
    'comicId': comicId,
  });

  List<String> pages(String? chapter) => [
    for (var i = 1; i <= 3; i++) 'file://translation-$comicId-$chapter-$i.png',
  ];

  setUpAll(() async {
    Log.isMuted = true;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = Directory.systemTemp.createTempSync('venerax-translation-history-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    await TranslationStore().init();
    App.isInitialized = true;
    debugDefaultTargetPlatformOverride = null;
    source = ComicSource(
      'Translation history source',
      remoteKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (id) async {
        detailLoads++;
        if (pendingDetails != null) return pendingDetails!.future;
        return failDetails ? const Res.error('Details failed') : Res(details());
      },
      null,
      (id, chapter) async {
        requestedChapters.add(chapter);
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
      'readerMode': 'galleryLeftToRight',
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
    comicId = 'comic-${++sequence}';
    sourceKey = remoteKey;
    chapters = null;
    chaptersComplete = null;
    failDetails = false;
    pendingDetails = null;
    detailLoads = 0;
    requestedChapters.clear();
    TranslationStore().clearAll();
  });

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      null,
    );
  });

  tearDownAll(() async {
    TranslationStore().close();
    ComicDetailsCache().close();
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    HistoryManager().close();
    LocalManager().close();
    App.domain.close();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    JsEngine().dispose();
    ComicSourceManager().remove(remoteKey);
    App.isInitialized = false;
    pixels.dispose();
    debugDefaultTargetPlatformOverride = null;
    Log.isMuted = false;
    final parent = Directory.systemTemp.absolute.path;
    if (!temp.absolute.path.startsWith('$parent${Platform.pathSeparator}')) {
      throw StateError('Test directory must remain inside system temp');
    }
    await temp.delete(recursive: true);
  });

  void cacheImage(ImageProvider provider) {
    PaintingBinding.instance.imageCache.putIfAbsent(
      provider,
      () => OneFrameImageStreamCompleter(
        Future.value(ImageInfo(image: pixels.clone())),
      ),
    );
  }

  void cachePages(List<String> images, String eid) {
    for (var i = 0; i < images.length; i++) {
      for (final resize in [false, true]) {
        cacheImage(
          ReaderImageProvider(
            images[i],
            sourceKey == 'local' ? null : sourceKey,
            comicId,
            eid,
            i + 1,
            enableResize: resize,
          ),
        );
      }
    }
  }

  Future<void> pumpIo(WidgetTester tester) async {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 25));
  }

  Future<void> waitUntil(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 100 && !ready(); i++) {
      await pumpIo(tester);
    }
    expect(ready(), isTrue);
    expect(tester.takeException(), isNull);
  }

  Future<dynamic> waitReader(WidgetTester tester) async {
    await waitUntil(tester, () {
      if (find.byType(Reader).evaluate().isEmpty) return false;
      final dynamic reader = tester.state(find.byType(Reader));
      return !reader.isLoading && reader.images != null;
    });
    final dynamic reader = tester.state(find.byType(Reader));
    expect(reader.images.length, 3);
    return reader;
  }

  Future<void> mount(WidgetTester tester, Widget child) async {
    cacheImage(CachedImageProvider('', sourceKey: sourceKey, cid: comicId));
    for (final id in <String?>['0', 'A', 'B', null]) {
      cachePages(pages(id), id ?? '0');
    }
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        builder: (context, child) => Material(child: child),
        home: Scaffold(body: child),
      ),
    );
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(minutes: 2));
    var done = false;
    Object? error;
    await tester.runAsync(() async {
      unawaited(
        DatabaseGateway.instance
            .runExclusive(() async {})
            .then(
              (_) => done = true,
              onError: (Object value) {
                error = value;
                done = true;
              },
            ),
      );
    });
    for (var i = 0; i < 500 && !done; i++) {
      await pumpIo(tester);
    }
    expect(error, isNull);
    expect(done, isTrue, reason: 'History writes must finish before reopening');
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  History savedHistory() {
    HistoryManager().cachedHistories.clear();
    return HistoryManager().find(comicId, getType())!;
  }

  void seedTranslation(String eid) {
    final identity = TranslationChapterIdentity(
      scopePrefix: 'pageTranslation@2@auto>zh@$sourceKey@$comicId@$eid@',
      sourceKey: sourceKey,
      comicId: comicId,
      chapterId: eid,
      sourceLang: 'auto',
      targetLang: 'zh',
      comicTitle: details().title,
      chapterTitle: 'Translated chapter $eid',
    );
    TranslationStore().put(
      '${identity.scopePrefix}page1',
      const [],
      chapter: identity,
    );
  }

  Future<void> openWorkspace(WidgetTester tester, String eid) async {
    seedTranslation(eid);
    await mount(
      tester,
      Builder(
        builder: (context) => TextButton(
          onPressed: () => openTranslatedChaptersPage(
            context,
            TranslationStore().comics.single,
          ),
          child: const Text('Open workspace'),
        ),
      ),
    );
    await tester.tap(find.text('Open workspace'));
    await waitUntil(
      tester,
      () => find.byKey(ValueKey('translation-menu-$eid')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
  }

  Future<void> readChapter(WidgetTester tester, String eid) async {
    await tester.tap(find.byKey(ValueKey('translation-menu-$eid')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Read chapter'));
    await tester.pump();
  }

  Future<LocalComic> addLocal(
    WidgetTester tester, {
    bool remote = false,
  }) async {
    sourceKey = remote ? remoteKey : 'local';
    final local = LocalComic(
      id: comicId,
      title: details().title,
      subtitle: '',
      tags: const [],
      directory: '${temp.path}/$comicId',
      chapters: chapters,
      cover: '',
      comicType: getType(),
      downloadedChapters: chapters?.ids.toList() ?? const [],
      createdAt: DateTime(2026, 12, 8),
    );
    await tester.runAsync(() async {
      for (final id in chapters?.ids ?? ['0']) {
        final folder = Directory(local.chapterDirectory(id));
        await folder.create(recursive: true);
        for (var page = 1; page <= 3; page++) {
          await File('${folder.path}/$page.png').writeAsBytes(imageBytes);
        }
      }
      await LocalManager().add(local);
    });
    return local;
  }

  Future<void> cacheLocal(WidgetTester tester, LocalComic local) async {
    for (final id in local.chapters?.ids ?? ['0']) {
      final files = (await tester.runAsync(
        () => LocalManager().getImagesForComic(local, id),
      ))!;
      cachePages(files, id);
    }
  }

  for (final chaptered in [false, true]) {
    testWidgets(
      'local ${chaptered ? 'real zero chapter' : 'chapterless comic'} reads from workspace then resumes',
      (tester) async {
        if (chaptered) {
          chapters = const ComicChapters({'A': 'First', '0': 'Real zero'});
        }
        final local = await addLocal(tester);
        try {
          expect(ComicDetailsCache().find(sourceKey, comicId), isNull);
          await cacheLocal(tester, local);
          await openWorkspace(tester, '0');
          await readChapter(tester, '0');
          final dynamic reader = await waitReader(tester);
          expect(
            tester.widget<Reader>(find.byType(Reader)).chapters?.ids,
            chaptered ? ['A', '0'] : null,
          );
          expect(reader.toPage(2), isTrue);
          await pumpIo(tester);
          expect(reader.page, 2);
          await close(tester);
          expect(savedHistory().chapterId, chaptered ? '0' : null);
          expect(savedHistory().page, 2);
          await cacheLocal(tester, local);
          await mount(
            tester,
            ReaderWithLoading(id: comicId, sourceKey: sourceKey),
          );
          final dynamic resumed = await waitReader(tester);
          expect(resumed.page, 2);
          expect(resumed.eid, '0');
          expect(requestedChapters, isEmpty);
        } finally {
          await close(tester);
          LocalManager().deleteComic(local, false);
        }
      },
    );
  }

  for (final chaptered in [false, true]) {
    testWidgets(
      'remote ${chaptered ? 'real zero chapter' : 'chapterless comic'} uses reliable details and resumes',
      (tester) async {
        if (chaptered) {
          chapters = const ComicChapters({'A': 'First', '0': 'Real zero'});
        }
        try {
          await openWorkspace(tester, '0');
          expect(detailLoads, 1);
          await readChapter(tester, '0');
          final dynamic reader = await waitReader(tester);
          expect(requestedChapters, [chaptered ? '0' : null]);
          expect(
            detailLoads,
            1,
            reason: 'Reading reuses complete cached details',
          );
          expect(reader.toPage(2), isTrue);
          await tester.pumpAndSettle();
          await close(tester);
          expect(savedHistory().chapterId, chaptered ? '0' : null);
          expect(savedHistory().page, 2);
          requestedChapters.clear();
          await mount(
            tester,
            ReaderWithLoading(id: comicId, sourceKey: sourceKey),
          );
          final dynamic resumed = await waitReader(tester);
          expect(resumed.page, 2);
          expect(requestedChapters, [chaptered ? '0' : null]);
        } finally {
          await close(tester);
        }
      },
    );
  }

  testWidgets(
    'missing details never fabricate chapters and reading can retry',
    (tester) async {
      final previous = History.fromModel(
        model: details(),
        ep: 2,
        page: 2,
        chapterId: 'B',
      );
      HistoryManager().addHistory(previous);
      failDetails = true;
      try {
        await openWorkspace(tester, '0');
        await readChapter(tester, '0');
        await tester.pumpAndSettle();
        expect(find.byType(Reader), findsNothing);
        expect(requestedChapters, isEmpty);
        expect(savedHistory().chapterId, 'B');
        expect(savedHistory().page, 2);
        expect(
          savedHistory().time.millisecondsSinceEpoch,
          previous.time.millisecondsSinceEpoch,
        );
        failDetails = false;
        await readChapter(tester, '0');
        await waitReader(tester);
        expect(requestedChapters, [null]);
        await close(tester);
        expect(savedHistory().chapterId, isNull);
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets(
    'selection follows reliable grouped directory after workspace order changes',
    (tester) async {
      chapters = const ComicChapters.grouped({
        'Original': {'A': 'First', 'B': 'Selected'},
      });
      try {
        await openWorkspace(tester, 'B');
        chapters = const ComicChapters.grouped({
          'New first': {'B': 'Selected'},
          'New second': {'A': 'First'},
        });
        ComicDetailsCache().update(sourceKey, comicId, details());
        await readChapter(tester, 'B');
        final dynamic reader = await waitReader(tester);
        expect(requestedChapters, ['B']);
        expect(reader.eid, 'B');
        await close(tester);
        expect(savedHistory().chapterId, 'B');
        expect(savedHistory().ep, 1);
        expect(savedHistory().group, 1);
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets('incomplete directory refuses reading and refreshes on retry', (
    tester,
  ) async {
    chaptersComplete = false;
    try {
      await openWorkspace(tester, '0');
      await readChapter(tester, '0');
      await tester.pumpAndSettle();
      expect(find.byType(Reader), findsNothing);
      expect(requestedChapters, isEmpty);
      expect(HistoryManager().find(comicId, getType()), isNull);
      chaptersComplete = true;
      await readChapter(tester, '0');
      await waitReader(tester);
      expect(requestedChapters, [null]);
      expect(detailLoads, 3);
    } finally {
      await close(tester);
    }
  });

  for (final chaptered in [false, true]) {
    testWidgets(
      'downloaded remote ${chaptered ? 'zero chapter' : 'chapterless comic'} reads and resumes offline without metadata cache',
      (tester) async {
        if (chaptered) {
          chapters = const ComicChapters({'A': 'First', '0': 'Real zero'});
        }
        final local = await addLocal(tester, remote: true);
        failDetails = true;
        try {
          expect(ComicDetailsCache().find(sourceKey, comicId), isNull);
          await cacheLocal(tester, local);
          await openWorkspace(tester, '0');
          await readChapter(tester, '0');
          final dynamic reader = await waitReader(tester);
          expect(reader.toPage(2), isTrue);
          await pumpIo(tester);
          await close(tester);
          expect(savedHistory().chapterId, chaptered ? '0' : null);
          expect(savedHistory().page, 2);
          await cacheLocal(tester, local);
          await mount(
            tester,
            TextButton(
              onPressed: local.read,
              child: const Text('Resume offline'),
            ),
          );
          await tester.tap(find.text('Resume offline'));
          final dynamic resumed = await waitReader(tester);
          expect(resumed.page, 2);
          expect(resumed.eid, '0');
          expect(requestedChapters, isEmpty);
          expect(
            detailLoads,
            1,
            reason:
                'Only opening the workspace tries to hydrate remote metadata',
          );
        } finally {
          await close(tester);
          LocalManager().deleteComic(local, false);
        }
      },
    );
  }

  testWidgets(
    'known unique chapter in incomplete cached directory opens without refreshing',
    (tester) async {
      chapters = const ComicChapters.grouped({
        'Known': {'A': 'First', '0': 'Real zero'},
      });
      chaptersComplete = false;
      ComicDetailsCache().update(sourceKey, comicId, details());
      failDetails = true;
      try {
        await openWorkspace(tester, '0');
        await readChapter(tester, '0');
        final dynamic reader = await waitReader(tester);
        expect(reader.eid, '0');
        expect(requestedChapters, ['0']);
        expect(detailLoads, 0);
        await close(tester);
        expect(savedHistory().chapterId, '0');
      } finally {
        await close(tester);
      }
    },
  );

  testWidgets('pending details do not open a reader over a different route', (
    tester,
  ) async {
    failDetails = true;
    try {
      await openWorkspace(tester, '0');
      failDetails = false;
      pendingDetails = Completer<Res<ComicDetails>>();
      await readChapter(tester, '0');
      expect(detailLoads, 2);
      unawaited(
        App.rootNavigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => const Scaffold(body: Text('Other page')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      pendingDetails!.complete(Res(details()));
      await pumpIo(tester);
      await pumpIo(tester);
      expect(find.text('Other page'), findsOneWidget);
      expect(find.byType(Reader), findsNothing);
      expect(requestedChapters, isEmpty);
      expect(HistoryManager().find(comicId, getType()), isNull);
      App.rootNavigatorKey.currentState!.pop();
      await tester.pumpAndSettle();
      pendingDetails = null;
      await readChapter(tester, '0');
      await waitReader(tester);
      expect(requestedChapters, [null]);
    } finally {
      if (pendingDetails?.isCompleted == false) {
        pendingDetails!.complete(Res(details()));
      }
      pendingDetails = null;
      await close(tester);
    }
  });

  for (final ambiguous in [false, true]) {
    testWidgets(
      '${ambiguous ? 'ambiguous' : 'missing'} translated chapter preserves existing history',
      (tester) async {
        chapters = const ComicChapters({'A': 'First', 'B': 'Selected'});
        HistoryManager().addHistory(
          History.fromModel(model: details(), ep: 2, page: 2, chapterId: 'B'),
        );
        try {
          await openWorkspace(tester, 'B');
          chapters = ambiguous
              ? const ComicChapters.grouped({
                  'One': {'B': 'First B'},
                  'Two': {'B': 'Second B'},
                })
              : const ComicChapters({'A': 'First'});
          ComicDetailsCache().update(sourceKey, comicId, details());
          await readChapter(tester, 'B');
          await tester.pumpAndSettle();
          expect(find.byType(Reader), findsNothing);
          expect(requestedChapters, isEmpty);
          expect(savedHistory().chapterId, 'B');
          expect(savedHistory().ep, 2);
          expect(savedHistory().page, 2);
        } finally {
          await close(tester);
        }
      },
    );
  }
}
