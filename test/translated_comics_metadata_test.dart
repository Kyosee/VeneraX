import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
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
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/foundation/image_provider/cached_image.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/history_page.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/utils/translations.dart';

const _detailsCover = CachedImageProvider(
  'https://example.invalid/details.jpg',
  sourceKey: 'online',
  cid: 'details',
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final windows = TargetPlatformVariant.only(TargetPlatform.windows);
  final type = ComicType.fromKey('online');
  final history = HistoryManager();
  final favorites = LocalFavoritesManager();
  final requests = <String>[];
  late Directory temp;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('venera-translation-library-');
    App.dataPath = App.cachePath = temp.path;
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
    await TranslationStore().init();
    await history.init();
    await favorites.init();
    await ReadLaterManager().init();
    favorites.createFolder('Books');
    ComicSourceManager().add(
      ComicSource(
        'Online',
        'online',
        null,
        null,
        null,
        null,
        const [],
        null,
        null,
        (id) async {
          requests.add(id);
          return Res(
            ComicDetails.fromJson({
              'title': 'From details',
              'sourceKey': 'online',
              'comicId': id,
              'cover': _detailsCover.url,
              'tags': <String, List<String>>{},
              'chapters': {'1': 'First'},
            }),
          );
        },
        null,
        (id, chapter) async {
          requests.add('page $id');
          return const Res.error('No reading expected');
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
      ),
    );
    appdata.settings['language'] = 'en-US';
    appdata.settings['holidayEffects'] = false;
    appdata.settings['homeSections'] = [
      for (var section in kHomeSections)
        {'id': section.id, 'visible': section.id == 'translatedComics'},
    ];
  });

  tearDownAll(() async {
    await appdata.writeImplicitData();
    ComicSourceManager().remove('online');
    TranslationStore().close();
    ComicDetailsCache().close();
    favorites.close();
    history.close();
    ReadLaterManager().close();
    LocalManager().close();
    JsEngine().dispose();
    App.domain.close();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    CacheManager.instance = null;
    temp.deleteSync(recursive: true);
  });

  setUp(() {
    requests.clear();
    appdata.implicitData['imageTranslationEnabledComics'] = <String, bool>{};
  });

  Future<void> enable(
    WidgetTester tester,
    String id, {
    String source = 'online',
  }) async {
    await tester.runAsync(() async {
      ImageTranslationService.setEnabledForComic(id, source, true);
      await appdata.writeImplicitData();
    });
  }

  Future<void> cacheImage(WidgetTester tester, ImageProvider provider) async {
    final pixels = await tester.runAsync(
      () => createTestImage(width: 20, height: 30),
    );
    PaintingBinding.instance.imageCache.putIfAbsent(
      provider,
      () => OneFrameImageStreamCompleter(
        SynchronousFuture(ImageInfo(image: pixels!)),
      ),
    );
  }

  Future<void> openLibrary(WidgetTester tester) async {
    final previous = requests.toList();
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Translation Library'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Not translated'));
    await tester.pumpAndSettle();
    expect(ImageTranslationService.translatedComics, isEmpty);
    expect(requests, previous);
  }

  void expectCard(
    WidgetTester tester,
    String title,
    CachedImageProvider cover,
  ) {
    final tile = find.byWidgetPredicate(
      (widget) =>
          widget is ComicTile &&
          widget.comic.id == cover.cid &&
          widget.comic.sourceKey == cover.sourceKey,
    );
    expect(tile, findsOneWidget);
    final comic = tester.widget<ComicTile>(tile).comic;
    expect((comic.title, comic.cover), (title, cover.url));
    expect(
      find.descendant(of: tile, matching: find.text(title)),
      findsOneWidget,
    );
    final image = tester.widget<AnimatedImage>(
      find.descendant(of: tile, matching: find.byType(AnimatedImage)),
    );
    expect(image.image, cover);
    expect(
      tester
          .widget<RawImage>(
            find.descendant(of: tile, matching: find.byType(RawImage)),
          )
          .image
          ?.width,
      20,
    );
  }

  testWidgets('details switch opens an unread card without loading pages', (
    tester,
  ) async {
    appdata.implicitData['translationGuidePrompts'] = false;
    App.isInitialized = true;
    addTearDown(() => App.isInitialized = false);
    tester.view.physicalSize = const Size(1200, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await cacheImage(tester, _detailsCover);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: const OverlayWidget(
          ComicPage(id: 'details', sourceKey: 'online'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.more_horiz).first);
    await tester.pumpAndSettle();
    // The guide tests also use synchronous preference writes under fake time.
    App.isBackgroundTask = true;
    try {
      await tester.tap(find.text('Enable AI translation'));
      await tester.pumpAndSettle();
    } finally {
      App.isBackgroundTask = false;
    }
    await tester.pump(const Duration(seconds: 3));
    expect(
      ImageTranslationService.isEnabledForComic('details', 'online'),
      isTrue,
    );
    await openLibrary(tester);
    expectCard(tester, 'From details', _detailsCover);
    expect(requests, ['details']);
    expect(history.find('details', type), isNull);
  }, variant: windows);

  testWidgets(
    'never read: a favorite supplies the untranslated card and search title',
    (tester) async {
      const id = 'book@42';
      const cover = CachedImageProvider(
        'https://example.invalid/favorite.jpg',
        sourceKey: 'online',
        cid: id,
      );
      favorites.addComic(
        'Books',
        FavoriteItem(
          id: id,
          name: 'Favorite story',
          coverPath: cover.url,
          author: '',
          type: type,
          tags: [],
        ),
      );
      await cacheImage(tester, cover);
      await enable(tester, id);
      await openLibrary(tester);
      expectCard(tester, 'Favorite story', cover);
      await tester.enterText(find.byType(EditableText), 'story');
      await tester.pumpAndSettle();
      expectCard(tester, 'Favorite story', cover);
      expect(history.find(id, type), isNull);
      favorites.updateTitle(id, type, 'Updated story');
      await tester.pumpAndSettle();
      expectCard(tester, 'Updated story', cover);
    },
    variant: windows,
  );

  testWidgets(
    'removing a history entry keeps the card without restoring history',
    (tester) async {
      const id = 'read';
      const cover = CachedImageProvider(
        'https://example.invalid/history.jpg',
        sourceKey: 'online',
        cid: id,
      );
      final record = History.fromMap({
        'id': id,
        'type': type.value,
        'title': 'History story',
        'cover': cover.url,
        'ep': 2,
        'page': 7,
        'time': DateTime(2026).millisecondsSinceEpoch,
      });
      history.addHistory(record);
      await cacheImage(tester, cover);
      await enable(tester, id);
      await openLibrary(tester);
      expectCard(tester, record.title, cover);
      await tester.pumpWidget(const SizedBox.shrink());
      await cacheImage(tester, findImageProvider(record)!);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          home: const OverlayWidget(HistoryPage()),
        ),
      );
      await tester.pumpAndSettle();
      final tile = tester.widget<ComicTile>(find.byType(ComicTile));
      tile.menuOptions!.firstWhere((entry) => entry.text == 'Remove').onClick();
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete record'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      expect(history.getAll(), isEmpty);
      await openLibrary(tester);
      expectCard(tester, record.title, cover);
      expect(history.getAll(), isEmpty);
      expect(history.find(id, type)!.page, 7);

      await history.clearReadingProgress(id, type);
      await tester.pumpAndSettle();
      expect(find.text(id), findsOneWidget);
      await openLibrary(tester);
      expect(find.text(id), findsOneWidget);
      expect(find.byType(AnimatedImage), findsNothing);
      expect(history.find(id, type), isNull);
    },
    variant: windows,
  );

  testWidgets('same ID uses only its own details cache or source row', (
    tester,
  ) async {
    const id = 'shared';
    const cached = CachedImageProvider(
      'https://example.invalid/cached.jpg',
      sourceKey: 'online',
      cid: id,
    );
    const mirrored = CachedImageProvider(
      'https://example.invalid/mirror.jpg',
      sourceKey: 'other',
      cid: id,
    );
    ComicDetailsCache().update(
      'online',
      id,
      ComicDetails.fromJson({
        'title': 'Cached story',
        'sourceKey': 'online',
        'comicId': id,
        'cover': cached.url,
        'tags': <String, List<String>>{},
      }),
    );
    App.domain.initSync(temp.path);
    final online = SourcePlatformResolver.fromSourceKey('online');
    final other = SourcePlatformResolver.fromSourceKey('other');
    App.domain.ensureComicSource(
      platform: online,
      sourceComicId: id,
      title: 'Older story',
      coverUri: cached.url,
    );
    App.domain.ensureComicSource(
      platform: other,
      sourceComicId: id,
      title: 'Mirrored story',
      coverUri: mirrored.url,
    );
    App.domain.linkSourceComics(
      sourcePlatform: online,
      sourceComicId: id,
      targetPlatform: other,
      targetSourceComicId: id,
    );
    await cacheImage(tester, cached);
    await cacheImage(tester, mirrored);
    await enable(tester, id);
    await enable(tester, id, source: 'other');
    await enable(tester, id, source: 'unknown');
    await openLibrary(tester);
    expectCard(tester, 'Cached story', cached);
    expectCard(tester, 'Mirrored story', mirrored);
    expect(find.text(id), findsOneWidget);
    expect(find.byType(AnimatedImage), findsNWidgets(2));
  }, variant: windows);

  testWidgets(
    'read later keeps its title and borrows only the missing cover',
    (tester) async {
      const id = 'later';
      const cover = CachedImageProvider(
        'https://example.invalid/partial.jpg',
        sourceKey: 'online',
        cid: id,
      );
      ComicDetailsCache().update(
        'online',
        id,
        ComicDetails.fromJson({
          'title': 'Stale title',
          'sourceKey': 'online',
          'comicId': id,
          'cover': cover.url,
          'tags': <String, List<String>>{},
        }),
      );
      await ReadLaterManager().addItem(
        ReadLaterItem(
          id: id,
          type: type,
          title: 'Read later title',
          cover: '  ',
          time: DateTime(2026),
        ),
      );
      await cacheImage(tester, cover);
      await enable(tester, id);
      await openLibrary(tester);
      expectCard(tester, 'Read later title', cover);
      await ReadLaterManager().remove(id, type);
      await tester.pumpAndSettle();
      expectCard(tester, 'Stale title', cover);
    },
    variant: windows,
  );

  for (final menu in [false, true]) {
    testWidgets('details refreshes a missing card on return, menu=$menu', (
      tester,
    ) async {
      final id = 'missing-$menu';
      final cover = CachedImageProvider(
        _detailsCover.url,
        sourceKey: 'online',
        cid: id,
      );
      await cacheImage(tester, cover);
      await enable(tester, id);
      await openLibrary(tester);
      expect(find.text(id), findsOneWidget);
      final tile = find.byType(ComicTile);
      if (menu) {
        tester
            .widget<ComicTile>(tile)
            .menuOptions!
            .firstWhere((entry) => entry.text == 'Open comic details')
            .onClick();
      } else {
        await tester.tap(tile);
      }
      await tester.pumpAndSettle();
      expect(requests, [id]);
      expect(tester.widget<ComicPage>(find.byType(ComicPage)).cover, isNull);
      Navigator.of(tester.element(find.byType(ComicPage))).pop();
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(EditableText), 'From details');
      await tester.pumpAndSettle();
      expectCard(tester, 'From details', cover);
      expect(requests, [id]);
    }, variant: windows);
  }

  test(
    'listing a cached title leaves malformed rows and visit times intact',
    () {
      final cache = ComicDetailsCache();
      cache.update(
        'online',
        'navigation',
        ComicDetails.fromJson({
          'title': 'Original',
          'sourceKey': 'online',
          'comicId': 'normalized',
          'cover': 'cover',
          'tags': <String, List<String>>{},
        }),
      );
      cache.close();
      final path = '${temp.path}/details_cache.db';
      final gateway = DatabaseGateway.instance;
      final db = gateway.openManaged(path);
      db.execute(
        "UPDATE details_cache SET time = 1 WHERE comic_id = 'navigation'",
      );
      db.execute(
        "INSERT INTO details_cache VALUES ('online', 'corrupt', 'bad json', 1)",
      );
      gateway.closeManaged(path);
      expect(ComicDetailsCache.peekTitleAndCover('online', 'navigation'), (
        title: 'Original',
        cover: 'cover',
      ));
      expect(ComicDetailsCache.peekTitleAndCover('online', 'corrupt'), isNull);
      ComicDetailsCache().close();
      final check = gateway.openManaged(path);
      try {
        expect(
          check.select("SELECT time FROM details_cache WHERE time = 1"),
          hasLength(2),
        );
      } finally {
        gateway.closeManaged(path);
      }
    },
  );
}
