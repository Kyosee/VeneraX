import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/app_page_route.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/local_comics_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

class _RouteObserver extends NavigatorObserver {
  Route<dynamic>? lastPush;

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    lastPush = route;
  }
}

class _PausedDirectory extends Fake implements Directory {
  _PausedDirectory(this.directory, this.started, this.release);

  final Directory directory;
  final Completer<void> started;
  final Completer<void> release;

  @override
  Stream<FileSystemEntity> list({
    bool recursive = false,
    bool followLinks = true,
  }) async* {
    if (!started.isCompleted) started.complete();
    await release.future;
    yield* directory.list(recursive: recursive, followLinks: followLinks);
  }
}

final class _PausedScan extends IOOverrides {
  _PausedScan(this.path);

  final String path;
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  Directory createDirectory(String path) {
    final directory = super.createDirectory(path);
    return p.equals(path, this.path)
        ? _PausedDirectory(directory, started, release)
        : directory;
  }
}

final class _DirectoryReads extends IOOverrides {
  final paths = <String>[];

  @override
  Directory createDirectory(String path) {
    paths.add(path);
    return super.createDirectory(path);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final local = LocalManager();
  final favorites = LocalFavoritesManager();
  final history = HistoryManager();
  late Directory root;
  late String previousDataPath;
  late String previousCachePath;
  late String initialClickBehavior;
  late List<int> cover;

  Future<LocalComic> addComic(
    String id, {
    int? size,
    ComicChapters? chapters,
  }) async {
    final directory = '${root.path}/comics/$id';
    if (size != null) {
      await Directory(directory).create(recursive: true);
      await File('$directory/cover.png').writeAsBytes(cover);
      for (final chapter in chapters?.ids ?? const ['']) {
        final pages = Directory(p.join(directory, chapter));
        await pages.create(recursive: true);
        final page = File(p.join(pages.path, 'page.bin'));
        await page.writeAsBytes(List.filled(size, 0));
      }
    }
    final comic = LocalComic(
      id: id,
      title: 'Comic $id',
      subtitle: 'Author',
      tags: const [],
      directory: directory,
      chapters: chapters,
      cover: 'cover.png',
      comicType: ComicType.local,
      downloadedChapters: chapters?.ids.toList() ?? const [],
      createdAt: DateTime.utc(2026),
    );
    await local.add(comic);
    return comic;
  }

  setUpAll(() async {
    root = await Directory.systemTemp.createTemp('venera-local-ui-');
    previousDataPath = App.dataPath;
    previousCachePath = App.cachePath;
    App.dataPath = root.path;
    App.cachePath = '${root.path}/cache';
    await appdata.init();
    initialClickBehavior = appdata.settings['onClickLocalComic'];
    await JsEngine().init();
    await ComicSourceManager().init();
    final previousTarget = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      await local.init();
    } finally {
      debugDefaultTargetPlatformOverride = previousTarget;
    }
    await favorites.init();
    await history.init();
    await AppTranslation.init();
    await CacheManager().ready;
    favorites.createFolder('Keep');
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawColor(Colors.white, ui.BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(1, 1);
    try {
      cover = (await image.toByteData(
        format: ui.ImageByteFormat.png,
      ))!.buffer.asUint8List();
    } finally {
      image.dispose();
      picture.dispose();
    }
    await addComic(
      'small',
      size: 1,
      chapters: const ComicChapters({'1': 'First', '2': 'Second'}),
    );
    await addComic('large', size: 100);
    await addComic('missing');
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    await DatabaseGateway.instance.runExclusive(() async {});
    local.close();
    favorites.close();
    history.close();
    JsEngine().dispose();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    CacheManager.instance = null;
    await root.delete(recursive: true);
    App.dataPath = previousDataPath;
    App.cachePath = previousCachePath;
  });

  setUp(() {
    appdata.settings['language'] = 'en-US';
    appdata.settings['onClickLocalComic'] = 'viewDetail';
    appdata.implicitData['local_sort'] = 'default';
  });

  Future<_RouteObserver> open(
    WidgetTester tester,
    Widget page, {
    double width = 390,
  }) async {
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final observer = _RouteObserver();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        navigatorObservers: [observer],
        home: page,
      ),
    );
    await tester.pumpAndSettle();
    observer.lastPush = null;
    return observer;
  }

  SliverGridComics grid(WidgetTester tester) =>
      tester.widget<SliverGridComics>(find.byType(SliverGridComics));

  List<String> ids(WidgetTester tester) =>
      grid(tester).comics.map((comic) => comic.id).toList();

  Future<void> waitFor(WidgetTester tester, bool Function() complete) async {
    final timer = Stopwatch()..start();
    while (timer.elapsed < const Duration(seconds: 5)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
      if (complete() &&
          find.byType(LinearProgressIndicator).evaluate().isEmpty) {
        await tester.pumpAndSettle();
        return;
      }
    }
    fail('Local library did not finish updating');
  }

  Future<void> selectSort(WidgetTester tester, String label) async {
    await tester.tap(find.byTooltip('Sort'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
    await tester.pumpAndSettle();
  }

  test('local comics open details by default', () {
    expect(initialClickBehavior, 'viewDetail');
  });

  test(
    'export availability checks local folders off the calling isolate',
    () async {
      final reads = _DirectoryReads();
      expect(
        await IOOverrides.runWithIOOverrides(local.hasComicsWithImages, reads),
        isTrue,
      );
      expect(
        reads.paths.where((path) => path.startsWith('${root.path}/comics')),
        isEmpty,
      );
      final available = [
        local.find('small', ComicType.local)!,
        local.find('large', ComicType.local)!,
      ];
      for (final comic in available) {
        Directory(comic.baseDir).renameSync('${comic.baseDir}.hidden');
      }
      try {
        expect(await local.hasComicsWithImages(), isFalse);
      } finally {
        for (final comic in available) {
          Directory('${comic.baseDir}.hidden').renameSync(comic.baseDir);
        }
      }
    },
  );

  for (final locale in ['en-US', 'zh-CN', 'zh-TW']) {
    for (final width in [320.0, 1100.0]) {
      testWidgets('local click setting is searchable in $locale at $width', (
        tester,
      ) async {
        appdata.settings['language'] = locale;
        await open(tester, const SettingsPage(), width: width);
        await tester.enterText(
          find.byType(TextField).first,
          'Click local comic'.tl,
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('settings-result-Click local comic')),
        );
        await tester.pumpAndSettle();
        final row = find.widgetWithText(ListTile, 'Click local comic'.tl);
        expect(row.hitTestable(), findsOneWidget);
        expect(
          find.byKey(const ValueKey('settings-search-highlight')),
          findsOneWidget,
        );
        await tester.runAsync(() => tester.tap(row));
        await tester.pumpAndSettle();
        await tester.runAsync(() async {
          await tester.tap(find.text('Read'.tl).last);
          await appdata.saveData(false);
        });
        await tester.pumpAndSettle();
        expect(appdata.settings['onClickLocalComic'], 'read');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
      });
    }
  }

  for (final action in ['viewDetail', 'read']) {
    testWidgets('local click uses $action and keeps reading progress', (
      tester,
    ) async {
      appdata.settings['onClickLocalComic'] = action;
      final observer = await open(tester, const LocalComicsPage());
      final comics = grid(tester);
      final comic =
          comics.comics.firstWhere((c) => c.id == 'small') as LocalComic;
      history.addHistory(History.fromModel(model: comic, ep: 2, page: 8));
      comics.onTap!(comic, 0);
      final route = observer.lastPush! as AppPageRoute;
      // Inspect the actual destination without mounting native reader plugins.
      final destination = route.builder(
        tester.element(find.byType(LocalComicsPage)),
      );
      if (action == 'read') {
        final reader = destination as Reader;
        expect(reader.cid, 'small');
        expect(reader.initialChapter, 2);
        expect(reader.initialPage, 8);
        expect(reader.type, ComicType.local);
      } else {
        final details = destination as ComicPage;
        expect(details.id, 'small');
        expect(details.sourceKey, 'local');
      }
      App.rootNavigatorKey.currentState!.removeRoute(route);
      await tester.pumpAndSettle();
      expect(history.find('small', ComicType.local)!.page, 8);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }

  testWidgets('direct reading still warns for missing local files', (
    tester,
  ) async {
    appdata.settings['onClickLocalComic'] = 'read';
    await open(tester, const LocalComicsPage());
    final comics = grid(tester);
    comics.onTap!(comics.comics.firstWhere((c) => c.id == 'missing'), 0);
    await tester.pumpAndSettle();
    expect(find.text('Comic Not Available'), findsOneWidget);
    expect(find.byType(Reader), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  group('local batch collection', () {
    Finder tile(String id) => find.byKey(ValueKey(id));

    setUpAll(() {
      // Initialize before desktop variants try to register a window listener.
      DataSync();
    });

    Future<void> selectVolumes(WidgetTester tester) async {
      await tester.longPress(tile('large'));
      await tester.pumpAndSettle();
      await tester.tap(tile('small'));
      await tester.pumpAndSettle();
      expect(
        find.text('Selected @count'.tlParams({'count': 2})),
        findsOneWidget,
      );
    }

    Future<void> openCollectionDialog(WidgetTester tester) async {
      await tester.tap(find.byType(MenuButton));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add to collection'.tl));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('collection-target')), findsOneWidget);
      expect(grid(tester).selections, isEmpty);
    }

    Future<void> confirm(WidgetTester tester) async {
      var saved = false;
      void onSaved() => saved = true;
      appdata.addListener(onSaved);
      addTearDown(() => appdata.removeListener(onSaved));
      await tester.tap(find.text('Confirm'));
      // The picker can start reading a new member's cover as it closes.
      await waitFor(
        tester,
        () => saved && CachedImageProvider.loadingCount == 0,
      );
    }

    tearDown(() {
      appdata.settings[ComicCollectionStore.settingsKey] = [];
      ComicSourceManager().refreshCollectionSources();
    });

    testWidgets(
      'long press creates a collection in selection order and keeps chapters',
      (tester) async {
        final comic = local.find('small', ComicType.local)!;
        history.addHistory(History.fromModel(model: comic, ep: 2, page: 1));
        await open(tester, const LocalComicsPage());
        await selectVolumes(tester);
        await openCollectionDialog(tester);
        await confirm(tester);

        final saved = ComicCollectionStore.all().single;
        expect(saved.members.map((m) => m.refKey), [
          'local/large',
          'local/small',
        ]);
        final source = ComicSource.find(saved.sourceKey)!;
        final details = await source.loadComicInfo!(saved.id);
        final chapters = details.data.chapters!;
        expect(chapters.titles, ['Comic large', 'First', 'Second']);
        final pages = await tester.runAsync(
          () => source.loadComicPages!(saved.id, chapters.ids.last),
        );
        final path = p.join(comic.chapterDirectory('2'), 'page.bin');
        expect(pages!.data, ['file://$path']);
        expect(history.find(comic.id, comic.comicType)!.ep, 2);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
      }),
    );

    testWidgets(
      'search adds only missing results to an existing collection',
      (tester) async {
        appdata.settings[ComicCollectionStore.settingsKey] = [
          {
            'id': 'series',
            'name': 'Series',
            'members': [
              {'sourceKey': 'local', 'comicId': 'large'},
            ],
          },
        ];
        // The missing comic is filtered out before its thumbnail can load.
        final missing = local.find('missing', ComicType.local)!;
        final pixels = await tester.runAsync(() => createTestImage());
        final provider = findImageProvider(missing)!;
        imageCache.evict(provider);
        addTearDown(() => imageCache.evict(provider));
        imageCache.putIfAbsent(
          provider,
          () => OneFrameImageStreamCompleter(
            SynchronousFuture(ImageInfo(image: pixels!)),
          ),
        );
        await open(
          tester,
          const LocalComicsPage(),
          width: App.isDesktop ? 1100 : 390,
        );
        await tester.tap(find.byTooltip('Search'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'l');
        await tester.pumpAndSettle();
        expect(ids(tester), unorderedEquals(['small', 'large']));
        if (App.isDesktop) {
          await tester.tap(
            tile('small'),
            buttons: kSecondaryMouseButton,
            kind: PointerDeviceKind.mouse,
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Multi-Select'));
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Deselect'));
          await tester.pumpAndSettle();
          final menu = tester.widget<MenuButton>(find.byType(MenuButton));
          expect(
            menu.entries.map((e) => e.text),
            isNot(contains('Add to collection')),
          );
        } else {
          await tester.longPress(tile('small'));
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Select All'));
        await tester.pumpAndSettle();
        await openCollectionDialog(tester);
        await tester.tap(find.byKey(const ValueKey('collection-target')));
        await tester.pumpAndSettle();
        expect(find.text('Already included: 1 / 2'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('series')));
        await tester.pumpAndSettle();
        await confirm(tester);
        final saved = ComicCollectionStore.all().single;
        expect(saved.id, 'series');
        expect(saved.members.map((m) => m.comicId), ['large', 'small']);
        expect(saved.displayMode, CollectionDisplayMode.flat);
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: const TargetPlatformVariant({
        TargetPlatform.iOS,
        TargetPlatform.android,
        TargetPlatform.windows,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      }),
    );

    testWidgets(
      'cancel leaves the library and collections untouched',
      (tester) async {
        appdata.settings['language'] = 'zh-CN';
        await open(tester, const LocalComicsPage(), width: 320);
        final original = ids(tester);
        await selectVolumes(tester);
        await openCollectionDialog(tester);
        await tester.tap(find.byTooltip('取消'));
        await tester.pumpAndSettle();
        expect(ComicCollectionStore.all(), isEmpty);
        expect(ids(tester), original);
      },
      variant: TargetPlatformVariant.only(TargetPlatform.iOS),
    );
  });

  testWidgets(
    'size sorting is confirmed, persisted and filters current comics',
    (tester) async {
      await open(tester, const LocalComicsPage());
      final original = ids(tester);
      await selectSort(tester, 'Size Desc');
      await tester.tap(find.byIcon(Icons.close).last);
      await tester.pumpAndSettle();
      expect(appdata.implicitData['local_sort'], 'default');
      expect(ids(tester), original);

      final dynamic state = tester.state(find.byType(LocalComicsPage));
      for (final sort in ['size_asc', 'size_desc']) {
        await selectSort(tester, sort == 'size_asc' ? 'Size Asc' : 'Size Desc');
        await tester.runAsync(() => tester.tap(find.text('Confirm')));
        final expected = sort == 'size_asc'
            ? ['missing', 'small', 'large']
            : ['large', 'small', 'missing'];
        await waitFor(
          tester,
          () =>
              (state.comics as List<LocalComic>).map((c) => c.id).join(',') ==
              expected.join(','),
        );
        expect(ids(tester), expected);
        expect(appdata.implicitData['local_sort'], sort);
      }

      await tester.ensureVisible(find.text('Not Downloaded'));
      await tester.pump();
      await tester.tap(find.text('Not Downloaded'));
      await waitFor(tester, () => (state.comics as List).length == 1);
      expect(ids(tester), ['missing']);
      await tester.ensureVisible(find.text('All'));
      await tester.pump();
      await tester.tap(find.text('All'));
      await waitFor(tester, () => (state.comics as List).length == 3);
      final pause = _PausedScan(local.find('small', ComicType.local)!.baseDir);
      await tester.runAsync(() async {
        IOOverrides.runWithIOOverrides<void>(() => state.update(), pause);
      });
      await tester.pump();
      await tester.runAsync(
        () => pause.started.future.timeout(const Duration(seconds: 5)),
      );
      await tester.tap(find.byTooltip('Search'));
      await tester.pump();
      await tester.enterText(find.byType(TextField), 'small');
      expect((state.comics as List<LocalComic>).single.id, 'small');
      pause.release.complete();
      await waitFor(
        tester,
        () =>
            (state.comics as List<LocalComic>).map((c) => c.id).join(',') ==
            'small',
      );
      expect(ids(tester), ['small']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('delete switches remove favorites but retain history and files', (
    tester,
  ) async {
    late LocalComic comic;
    await tester.runAsync(() async {
      comic = await addComic('delete-ui', size: 5);
    });
    favorites.addComic(
      'Keep',
      FavoriteItem(
        id: comic.id,
        name: comic.title,
        author: comic.subtitle,
        coverPath: comic.cover,
        type: comic.comicType,
        tags: comic.tags,
      ),
    );
    history.addHistory(History.fromModel(model: comic, ep: 2, page: 8));
    await open(tester, const LocalComicsPage());
    final dynamic state = tester.state(find.byType(LocalComicsPage));
    final deleted = state.deleteComics([comic]) as Future<bool>;
    await tester.pumpAndSettle();
    expect(find.byType(SwitchListTile), findsNWidgets(3));
    expect(find.byType(CheckboxListTile), findsNothing);
    await tester.tap(find.text('Remove history'));
    await tester.tap(find.text('Also remove files on disk'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<SwitchListTile>(
            find.widgetWithText(SwitchListTile, 'Remove local favorite'),
          )
          .value,
      isTrue,
    );
    await tester.runAsync(() => tester.tap(find.text('Confirm')));
    await tester.pumpAndSettle();
    expect(await deleted, isTrue);
    expect(local.find(comic.id, comic.comicType), isNull);
    expect(favorites.find(comic.id, comic.comicType), isEmpty);
    expect(history.find(comic.id, comic.comicType)!.page, 8);
    expect(File('${comic.baseDir}/page.bin').existsSync(), isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('home preview follows the library order', (tester) async {
    final sections = appdata.settings['homeSections'];
    appdata.settings['holidayEffects'] = false;
    appdata.settings['homeSections'] = [
      for (final section in kHomeSections)
        {'id': section.id, 'visible': section.id == 'local'},
    ];
    addTearDown(() => appdata.settings['homeSections'] = sections);
    Future<void> sortBy(LocalSortType sort) async {
      await tester.runAsync(() async {
        local.sortType = sort;
        await appdata.writeImplicitData();
      });
      await tester.pump();
    }

    List<String> shown() => [
      for (final tile in tester.widgetList<SimpleComicTile>(
        find.byType(SimpleComicTile),
      ))
        tile.comic.id,
    ];

    await open(tester, const Scaffold(body: HomePage()));
    await waitFor(tester, () => find.byTooltip('Export').evaluate().isNotEmpty);
    final available = [
      local.find('small', ComicType.local)!,
      local.find('large', ComicType.local)!,
    ];
    for (final comic in available) {
      Directory(comic.baseDir).renameSync('${comic.baseDir}.hidden');
    }
    try {
      // Resizing reuses the result; a library notification invalidates it.
      tester.view.physicalSize = const Size(900, 390);
      await tester.pumpAndSettle();
      expect(find.byTooltip('Export'), findsOneWidget);
      await sortBy(LocalSortType.name);
      await waitFor(tester, () => find.byTooltip('Export').evaluate().isEmpty);
    } finally {
      for (final comic in available) {
        Directory('${comic.baseDir}.hidden').renameSync(comic.baseDir);
      }
    }
    tester.view.physicalSize = const Size(390, 900);
    await sortBy(LocalSortType.defaultSort);
    await waitFor(tester, () => find.byTooltip('Export').evaluate().isNotEmpty);
    await sortBy(LocalSortType.name);
    expect(shown(), ['large', 'missing', 'small']);
    await sortBy(LocalSortType.nameDesc);
    expect(shown(), ['small', 'missing', 'large']);

    await sortBy(LocalSortType.sizeDesc);
    await waitFor(tester, () => shown().join(',') == 'large,small,missing');

    await sortBy(LocalSortType.lastRead);
    final now = DateTime.now();
    for (final (id, minutes) in [('small', 2), ('large', 1)]) {
      history.addHistory(
        History.fromModel(model: local.find(id, ComicType.local)!, ep: 1, page: 1)
          ..time = now.subtract(Duration(minutes: minutes)),
      );
    }
    await tester.pump();
    expect(shown(), ['large', 'small', 'missing']);
    history.addHistory(
      history.find('small', ComicType.local)!..time = now,
    );
    await tester.pump();
    expect(shown(), ['small', 'large', 'missing']);
    for (final id in ['small', 'large']) {
      history.remove(id, ComicType.local);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });
}
