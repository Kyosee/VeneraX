import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/pages/reading_statistics_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  late Directory directory;
  late String originalDataPath;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppTranslation.init();
    directory = Directory.systemTemp.createTempSync('venera-home-hero-');
    originalDataPath = App.dataPath;
    App.dataPath = directory.path;
    await HistoryManager().init();
    await ReadLaterManager().init();
  });

  tearDownAll(() {
    ReadLaterManager().close();
    HistoryManager().close();
    App.dataPath = originalDataPath;
    directory.deleteSync(recursive: true);
  });

  setUp(() async {
    appdata.settings['language'] = 'en-US';
    appdata.settings['holidayEffects'] = false;
    appdata.settings['homeSections'] = [
      for (final section in kHomeSections)
        {
          'id': section.id,
          'visible': ['history', 'readLater'].contains(section.id),
        },
    ];
    await ReadLaterManager().clearAll();
    for (final history in HistoryManager().getAll()) {
      HistoryManager().remove(history.id, history.type);
    }
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  // Exercise image rendering without making HTTP requests.
  Future<void> cacheCovers(WidgetTester tester, Iterable<Comic> comics) async {
    for (final comic in comics) {
      final provider = findImageProvider(comic)!;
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
  }

  testWidgets('Edit Home hides only the selected thumbnail strip (#431)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final history = History.fromMap({
      'id': 'history-431',
      'type': 123,
      'title': 'Currently reading',
      'cover': 'https://example.invalid/history.png',
      'time': DateTime.now().millisecondsSinceEpoch,
      'ep': 1,
      'page': 7,
    });
    HistoryManager().addHistory(history);
    final later = ReadLaterItem(
      id: 'later-431',
      title: 'Saved',
      cover: 'https://example.invalid/later.png',
      type: history.type,
      time: history.time,
    );
    await ReadLaterManager().addMultiple([later]);
    await cacheCovers(tester, [history, later]);
    const home = MaterialApp(home: Scaffold(body: HomePage()));
    await tester.pumpWidget(home);
    await tester.pumpAndSettle();
    final tiles = find.byType(SimpleComicTile);
    expect(tiles, findsNWidgets(2));
    final statistics = find.byKey(const Key('home-reading-statistics-entry'));
    final originalY = tester.getTopLeft(statistics).dy;
    await tester.tap(find.byTooltip('Edit Home'));
    await tester.pumpAndSettle();
    final toggle = find.descendant(
      of: find.byKey(const ValueKey('edit-history')),
      matching: find.widgetWithText(SwitchListTile, 'Show thumbnails'),
    );
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.runAsync(() async {
      await tester.tap(find.byTooltip('Done'));
      await appdata.saveData(false);
    });
    await tester.pumpAndSettle();
    void checkHidden() {
      expect(find.text('History'), findsOneWidget);
      expect(find.text('1'), findsNWidgets(2));
      expect(tester.getTopLeft(statistics).dy, lessThan(originalY - 130));
      expect(tester.widget<SimpleComicTile>(tiles).comic.id, 'later-431');
      expect(HistoryManager().find(history.id, history.type)!.page, 7);
    }

    checkHidden();
    await tester.tap(statistics);
    await tester.pumpAndSettle();
    final page = find.byType(ReadingStatisticsPage);
    expect(page, findsOneWidget);
    Navigator.of(tester.element(page)).pop();
    await tester.pumpAndSettle();
    checkHidden();
    final saved = jsonDecode(
      File('${directory.path}/appdata.json').readAsStringSync(),
    );
    final synced = jsonDecode(
      File('${directory.path}/syncdata.json').readAsStringSync(),
    );
    expect(
      synced['settings']['homeSections'],
      saved['settings']['homeSections'],
    );
    await tester.pumpWidget(const SizedBox.shrink());
    appdata.settings['homeSections'] = saved['settings']['homeSections'];
    await tester.pumpWidget(home);
    await tester.pumpAndSettle();
    checkHidden();

    // Change just the two thumbnail flags through the sync import path.
    final List sections = synced['settings']['homeSections'];
    for (final section in sections) {
      if (section['id'] == 'history') section.remove('showThumbnails');
      if (section['id'] == 'readLater') section['showThumbnails'] = false;
    }
    await tester.runAsync(() async {
      appdata.syncData({
        'settings': {'homeSections': sections},
      });
      await appdata.saveData(false);
    });
    await tester.pumpAndSettle();
    expect(tester.widget<SimpleComicTile>(tiles).comic.id, history.id);
    expect(find.text('Read Later'), findsOneWidget);
    expect(find.text('1'), findsNWidgets(2));
    expect(tester.getTopLeft(statistics).dy, originalY);
    expect(tester.takeException(), isNull);
  });

  for (final sourceTypes in [
    [123],
    [123, 456],
  ]) {
    testWidgets(
      'home covers survive navigation with ${sourceTypes.length} sources',
      (tester) async {
        final histories = [
          for (final type in sourceTypes)
            History.fromMap({
              'id': 'shared-comic-id',
              'type': type,
              'title': 'History cover $type',
              'cover': 'https://example.invalid/$type.png',
              'time': DateTime.now().millisecondsSinceEpoch,
              'ep': 1,
              'page': 2,
            }),
        ];
        final readLater = [
          for (final history in histories)
            ReadLaterItem(
              id: history.id,
              title: history.title,
              cover: history.cover,
              type: history.type,
              time: history.time,
            ),
        ];
        for (final history in histories) {
          HistoryManager().addHistory(history);
        }
        await cacheCovers(tester, [...histories, ...readLater]);
        final navigatorKey = GlobalKey<NavigatorState>();
        await tester.pumpWidget(
          MaterialApp(
            navigatorKey: navigatorKey,
            home: const Scaffold(body: HomePage()),
          ),
        );
        await tester.pumpAndSettle();
        await ReadLaterManager().addMultiple(readLater);
        await tester.pumpAndSettle();
        expect(
          find.byType(SimpleComicTile),
          findsNWidgets(histories.length * 2),
        );

        for (final index in [0, histories.length]) {
          final hero = tester.widget<Hero>(find.byType(Hero).at(index));
          final tile = tester.widget<SimpleComicTile>(
            find.byType(SimpleComicTile).at(index),
          );
          navigatorKey.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => Scaffold(
                body: Hero(
                  tag: hero.tag,
                  child: AnimatedImage(image: findImageProvider(tile.comic)!),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          navigatorKey.currentState!.pop();
          await tester.pumpAndSettle();
          expect(tester.takeException(), isNull);
          expect(
            find.descendant(
              of: find.byType(SimpleComicTile),
              matching: find.byType(RawImage),
            ),
            findsNWidgets(histories.length * 2),
          );
        }

        await ReadLaterManager().clearAll();
        await tester.pumpAndSettle();
        expect(find.byType(SimpleComicTile), findsNWidgets(histories.length));
        for (final history in histories) {
          final saved = HistoryManager().find(history.id, history.type)!;
          expect(saved.cover, history.cover);
          expect(saved.page, 2);
        }
        expect(tester.takeException(), isNull);
      },
    );
  }
}
