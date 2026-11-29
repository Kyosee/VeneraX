import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_details_cache.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/utils/translations.dart';

const _folder = 'Reading';
const _sourceKey = 'favorites_scroll_test';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const memoryChannel = MethodChannel('flutter_memory_info');
  final favorites = LocalFavoritesManager();
  final type = ComicType.fromKey(_sourceKey);
  late Directory temp;
  late String cover;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('favorites-scroll-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    cover = 'file://${File('assets/app_icon.png').absolute.path}';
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
    await favorites.init();
    appdata.settings[CacheManager.directorySetting] = '';
    CacheManager.instance = null;
    await CacheManager().ready;
    ComicSourceManager().add(
      ComicSource(
        'Scroll test',
        _sourceKey,
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (id) async => Res(
          ComicDetails.fromJson({
            'title': 'Updated $id',
            'cover': cover,
            'comicId': id,
            'sourceKey': _sourceKey,
            'tags': <String, List<String>>{},
            'chapters': <String, String>{'1': 'Chapter 1'},
          }),
        ),
        null,
        (id, ep) async => Res([cover]),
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
      ),
    );
  });

  setUp(() {
    // Widget tests clear native channel mocks after every test.
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      (call) async =>
          call.method == 'getFreePhysicalMemorySize' ? 4 << 30 : null,
    );
    appdata.implicitData.clear();
    appdata.settings['language'] = 'en-US';
    appdata.settings['comicDisplayMode'] = 'detailed';
    appdata.settings['onClickFavorite'] = 'viewDetail';
    appdata.settings['moveFavoriteAfterRead'] = 'none';
    appdata.settings['followUpdatesAllFolders'] = false;
    appdata.implicitData['favoriteFolder'] = {
      'name': _folder,
      'isNetwork': false,
    };
    favorites.createFolder(_folder);
  });

  tearDown(() async {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      memoryChannel,
      null,
    );
    debugDefaultTargetPlatformOverride = null;
    await appdata.saveData(false);
  });

  tearDownAll(() {
    ComicSourceManager().remove(_sourceKey);
    ComicDetailsCache().close();
    favorites.close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    App.mainNavigatorKey = null;
    temp.deleteSync(recursive: true);
  });

  void seed(int count, {String folder = _folder, int start = 0}) {
    favorites.batchCopyFavoritesToFolder(folder, [
      for (var i = start; i < start + count; i++)
        FavoriteItem(
          id: 'book${i.toString().padLeft(4, '0')}',
          name: 'Book ${i.toString().padLeft(4, '0')}',
          type: type,
          coverPath: cover,
          author: 'Author',
          tags: const [],
          favoriteTime: DateTime(2024),
        ),
    ]);
  }

  Future<void> settleIO(WidgetTester tester) async {
    // Database isolates and file IO need real time between simulated frames.
    for (var i = 0; i < 30; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
  }

  Future<void> waitFor(WidgetTester tester, bool Function() ready) async {
    final elapsed = Stopwatch()..start();
    while (!ready() && elapsed.elapsed < const Duration(seconds: 10)) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(ready(), isTrue);
  }

  Future<void> closePage(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox.shrink());
    for (final folder in favorites.folderNames) {
      favorites.deleteFolder(folder);
    }
    var drained = false;
    // The gateway outlives this test's fake-async zone. Leave a real-zone tail.
    await tester.runAsync(() async {
      DatabaseGateway.instance
          .guardedRead(() async {})
          .then((_) => drained = true);
    });
    await waitFor(tester, () => drained);
    await settleIO(tester);
  }

  Completer<void> holdDatabaseReads() {
    final pending = Completer<void>();
    DatabaseGateway.instance.guardedRead(() => pending.future);
    addTearDown(() {
      if (!pending.isCompleted) pending.complete();
    });
    return pending;
  }

  Finder content(String folder) =>
      find.byKey(PageStorageKey('local_$folder'), skipOffstage: false);

  ScrollController controller(WidgetTester tester, [String folder = _folder]) =>
      tester
          .widget<SmoothCustomScrollView>(
            find.descendant(
              of: content(folder),
              matching: find.byType(
                SmoothCustomScrollView,
                skipOffstage: false,
              ),
              skipOffstage: false,
            ),
          )
          .controller!;

  Future<void> openPage(WidgetTester tester, {double width = 390}) async {
    tester.view.physicalSize = Size(width, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    App.mainNavigatorKey = App.rootNavigatorKey;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        builder: (context, child) => OverlayWidget(child!),
        home: const Scaffold(body: FavoritesPage()),
      ),
    );
    await settleIO(tester);
    await waitFor(
      tester,
      () => find.byType(SliverGridComics).evaluate().isNotEmpty,
    );
    expect(tester.takeException(), isNull);
  }

  Future<double> scrollDown(
    WidgetTester tester, [
    String folder = _folder,
  ]) async {
    controller(tester, folder).jumpTo(1600);
    await settleIO(tester);
    expect(controller(tester, folder).offset, 1600);
    return controller(tester, folder).offset;
  }

  for (final count in [499, 500, 1000]) {
    for (final mode in ['detailed', 'brief']) {
      testWidgets('$count $mode keeps position throughout repeated refreshes', (
        tester,
      ) async {
        seed(count);
        appdata.settings['comicDisplayMode'] = mode;
        await openPage(tester);
        final offset = await scrollDown(tester);
        final visibleTile = tester.widget<ComicTile>(
          find.byType(ComicTile).hitTestable().first,
        );
        final item = favorites.getComic(_folder, visibleTile.comic.id, type);
        for (var i = 0; i < 2; i++) {
          item.name = 'Updated $i';
          favorites.updateInfo(_folder, item);
          await tester.pump();
          await tester.pump(const Duration(milliseconds: 50));
          expect(
            controller(tester).offset,
            offset,
            reason: 'The pending refresh must not collapse the list.',
          );
        }
        await settleIO(tester);
        expect(controller(tester).offset, offset);
        final grid = tester.widget<SliverGridComics>(
          find.descendant(
            of: content(_folder),
            matching: find.byType(SliverGridComics),
          ),
        );
        expect(
          grid.comics.singleWhere((comic) => comic.id == item.id).title,
          'Updated 1',
        );
        expect(find.text('Updated 1'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await closePage(tester);
      });
    }
  }

  for (final platform in [
    TargetPlatform.android,
    TargetPlatform.iOS,
    TargetPlatform.windows,
    TargetPlatform.macOS,
    TargetPlatform.linux,
  ]) {
    testWidgets(
      'details return preserves position on $platform',
      (tester) async {
        seed(500, start: platform.index * 1000);
        await openPage(
          tester,
          width:
              platform == TargetPlatform.android ||
                  platform == TargetPlatform.iOS
              ? 390
              : 1200,
        );
        final offset = await scrollDown(tester);
        final card = find.byType(ComicTile).hitTestable().at(1);
        final id = tester.widget<ComicTile>(card).comic.id;
        await tester.tap(card);
        await tester.pump();
        await waitFor(
          tester,
          () => favorites.getComic(_folder, id, type).title == 'Updated $id',
        );
        await settleIO(tester);
        expect(find.byType(ComicPage), findsOneWidget);
        expect(controller(tester).offset, offset);
        App.mainNavigatorKey!.currentState!.pop();
        await settleIO(tester);
        await settleIO(tester);
        expect(controller(tester).offset, offset);
        expect(find.text('Updated $id'), findsOneWidget);
        expect(tester.takeException(), isNull);
        await closePage(tester);
      },
      variant: TargetPlatformVariant({platform}),
    );
  }

  testWidgets(
    'reader return preserves the list position after marking as read',
    (tester) async {
      seed(500);
      appdata.settings['followUpdatesAllFolders'] = true;
      appdata.settings['onClickFavorite'] = 'read';
      appdata.settings['readerMode'] = 'galleryLeftToRight';
      appdata.settings['adaptiveReading'] = false;
      appdata.settings['showChapterComments'] = false;
      appdata.settings['enableClockAndBatteryInfoInReader'] = false;
      appdata.settings['enableTurnPageByVolumeKey'] = false;
      appdata.settings['autoRemoveFromReadLater'] = false;
      appdata.settings['enablePageAnimation'] = false;
      appdata.settings['limitImageWidth'] = false;
      appdata.settings['readerPageSpacing'] = 0.0;
      await openPage(tester);
      final offset = await scrollDown(tester);
      var refreshes = 0;
      void onRefresh() => refreshes++;
      favorites.addListener(onRefresh);
      addTearDown(() => favorites.removeListener(onRefresh));
      final tile = find.byType(ComicTile).hitTestable().at(1);
      await tester.tap(tile);
      await tester.pump();
      await waitFor(tester, () => find.byType(Reader).evaluate().isNotEmpty);
      await waitFor(tester, () => refreshes > 0);
      await settleIO(tester);
      final reader = tester.widget<Reader>(find.byType(Reader));
      expect(controller(tester).offset, offset);
      App.mainNavigatorKey!.currentState!.pop();
      await settleIO(tester);
      await settleIO(tester);
      expect(controller(tester).offset, offset);
      expect(tester.takeException(), isNull);
      var historyWritten = false;
      HistoryManager()
          .addHistoryAsync(reader.history)
          .then((_) => historyWritten = true);
      await waitFor(tester, () => historyWritten);
      await closePage(tester);
      await tester.pump(const Duration(minutes: 2));
    },
  );

  for (final aggregated in ['all', 'subfolders']) {
    testWidgets('$aggregated retains position while refreshing 500 comics', (
      tester,
    ) async {
      favorites.createFolder('Child');
      seed(250);
      seed(250, folder: 'Child', start: 250);
      final folder = aggregated == 'all' ? localAllFolderLabel : _folder;
      if (aggregated == 'all') {
        appdata.implicitData['favoriteFolder'] = {
          'name': localAllFolderLabel,
          'isNetwork': false,
        };
      } else {
        favorites.moveFolder('Child', _folder);
        appdata.implicitData['local_favorites_include_subfolders'] = true;
      }
      await openPage(tester, width: 1200);
      final offset = await scrollDown(tester, folder);
      final item = favorites.getComic(_folder, 'book0010', type)
        ..name = 'Updated';
      favorites.updateInfo(_folder, item);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(controller(tester, folder).offset, offset);
      await settleIO(tester);
      expect(controller(tester, folder).offset, offset);
      expect(tester.takeException(), isNull);
      await closePage(tester);
    });
  }

  for (final otherCount in [10, 500]) {
    testWidgets(
      'large folder restores position after visiting $otherCount comics',
      (tester) async {
        seed(500);
        favorites.createFolder('Other');
        seed(otherCount, folder: 'Other', start: 500);
        await openPage(tester, width: 1200);
        final offset = await scrollDown(tester);
        Finder folderTile(String name) => find
            .descendant(
              of: find.byKey(const ValueKey('favorite_folder_list')),
              matching: find.text(name),
            )
            .hitTestable();
        await tester.tap(folderTile('Other'));
        await settleIO(tester);
        expect(controller(tester, 'Other').offset, 0);
        if (otherCount == 500) {
          controller(tester, 'Other').jumpTo(800);
          await settleIO(tester);
        }
        await tester.tap(folderTile(_folder));
        await settleIO(tester);
        expect(controller(tester).offset, offset);
        await tester.tap(folderTile('Other'));
        await settleIO(tester);
        expect(controller(tester, 'Other').offset, otherCount == 500 ? 800 : 0);
        expect(tester.takeException(), isNull);
        await closePage(tester);
      },
    );
  }

  testWidgets('full swipe removes a card immediately during a large refresh', (
    tester,
  ) async {
    seed(501);
    await openPage(tester);
    await scrollDown(tester);
    final pendingRead = holdDatabaseReads();
    favorites.updateInfo(_folder, favorites.getFolderComics(_folder).first);
    final card = find.byType(SwipeActionTile).hitTestable().at(1);
    final cardKey = tester.widget(card).key!;
    final tile = tester.widget<ComicTile>(
      find.descendant(of: card, matching: find.byType(ComicTile)),
    );
    await tester.timedDrag(
      card,
      Offset(-tester.getSize(card).width * .9, 0),
      const Duration(milliseconds: 400),
    );
    await tester.pump();
    for (var i = 0; i < 30; i++) {
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(favorites.comicExists(_folder, tile.comic.id, type), isFalse);
    expect(find.byKey(cardKey), findsNothing);
    expect(tester.takeException(), isNull);
    expect(favorites.folderComics(_folder), 500);
    await tester.tap(find.text('Undo'));
    pendingRead.complete();
    await settleIO(tester);
    expect(favorites.comicExists(_folder, tile.comic.id, type), isTrue);
    expect(tester.takeException(), isNull);
    await closePage(tester);
    await tester.pump(const Duration(seconds: 3));
  });

  for (final action in ['menu', 'batch']) {
    testWidgets(
      '$action deletion removes the card while a refresh is pending',
      (tester) async {
        seed(501);
        await openPage(tester);
        await scrollDown(tester);
        final pendingRead = holdDatabaseReads();
        favorites.updateInfo(_folder, favorites.getFolderComics(_folder).first);
        final tile = tester.widget<ComicTile>(
          find.byType(ComicTile).hitTestable().at(1),
        );
        tile.menuOptions!
            .firstWhere(
              (entry) =>
                  entry.text ==
                  (action == 'menu'
                      ? 'Remove from this folder'
                      : 'Multi-Select'),
            )
            .onClick();
        await tester.pump();
        if (action == 'batch') {
          tester
              .widgetList<MenuButton>(find.byType(MenuButton))
              .expand((button) => button.entries)
              .firstWhere((entry) => entry.text == 'Delete Comic')
              .onClick();
          await tester.pumpAndSettle();
          await tester.tap(find.text('Confirm'));
          await tester.pump();
        }
        expect(favorites.comicExists(_folder, tile.comic.id, type), isFalse);
        expect(
          tester
              .widgetList<ComicTile>(find.byType(ComicTile))
              .any((current) => current.comic.id == tile.comic.id),
          isFalse,
        );
        pendingRead.complete();
        await settleIO(tester);
        expect(favorites.folderComics(_folder), 500);
        expect(tester.takeException(), isNull);
        await closePage(tester);
      },
    );
  }

  for (final scope in [
    'folder',
    'subfoldersInside',
    'subfoldersOutside',
    'all',
  ]) {
    testWidgets(
      '$scope move updates visible membership before reload completes',
      (tester) async {
        favorites.createFolder('Destination');
        var sourceFolder = _folder;
        if (scope == 'subfoldersOutside') {
          favorites.createFolder('Child');
          favorites.moveFolder('Child', _folder);
          sourceFolder = 'Child';
        }
        seed(501, folder: sourceFolder);
        if (scope == 'subfoldersInside') {
          favorites.moveFolder('Destination', _folder);
        }
        if (scope.startsWith('subfolders')) {
          appdata.implicitData['local_favorites_include_subfolders'] = true;
        }
        final folder = scope == 'all' ? localAllFolderLabel : _folder;
        appdata.implicitData['favoriteFolder'] = {
          'name': folder,
          'isNetwork': false,
        };
        await openPage(tester, width: scope == 'folder' ? 390 : 1200);
        await scrollDown(tester, folder);
        final pendingRead = holdDatabaseReads();
        favorites.updateInfo(
          sourceFolder,
          favorites.getFolderComics(sourceFolder).first,
        );
        final tile = tester.widget<ComicTile>(
          find.byType(ComicTile).hitTestable().at(1),
        );
        tile.menuOptions!
            .firstWhere((entry) => entry.text == 'Move to folder')
            .onClick();
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(CheckboxListTile, 'Destination'));
        await tester.pump();
        await tester.tap(find.text('Move'));
        await tester.pumpAndSettle();
        if (scope != 'folder') {
          await tester.tap(find.text('Confirm'));
          await tester.pumpAndSettle();
        }
        expect(
          favorites.comicExists(sourceFolder, tile.comic.id, type),
          isFalse,
        );
        expect(
          favorites.comicExists('Destination', tile.comic.id, type),
          isTrue,
        );
        final staysInScope = scope == 'all' || scope == 'subfoldersInside';
        expect(
          tester
              .widget<SliverGridComics>(find.byType(SliverGridComics))
              .comics
              .any((comic) => comic.id == tile.comic.id),
          staysInScope,
        );
        pendingRead.complete();
        await settleIO(tester);
        expect(favorites.folderComics(sourceFolder), 500);
        expect(tester.takeException(), isNull);
        await closePage(tester);
      },
    );
  }

  testWidgets('shrinking and clearing the folder removes stale rows', (
    tester,
  ) async {
    seed(500);
    await openPage(tester);
    await scrollDown(tester);
    // Queue a large reload before shrinking so stale async results are ignored.
    favorites.updateInfo(_folder, favorites.getFolderComics(_folder).first);
    favorites.batchDeleteComics(
      _folder,
      favorites.getFolderComics(_folder).skip(2).toList(),
    );
    await settleIO(tester);
    expect(
      tester.widget<SliverGridComics>(find.byType(SliverGridComics)).comics,
      hasLength(2),
    );
    expect(
      controller(tester).offset,
      lessThanOrEqualTo(controller(tester).position.maxScrollExtent),
    );
    favorites.batchDeleteComics(_folder, favorites.getFolderComics(_folder));
    await settleIO(tester);
    expect(find.byType(ComicTile), findsNothing);
    expect(find.text('No comics'), findsOneWidget);
    expect(
      controller(tester).offset,
      lessThanOrEqualTo(controller(tester).position.maxScrollExtent),
    );
    expect(tester.takeException(), isNull);
    await closePage(tester);
  });
}
