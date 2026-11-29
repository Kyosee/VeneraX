import 'dart:io';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/tv_focus_card.dart';
import 'package:venera/components/tv_theme.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/pages/tv_home_page.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;

  setUpAll(() async {
    enableTvApp();
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    temp = await Directory.systemTemp.createTemp('tv-home-test-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    await ReadLaterManager().init();
    debugDefaultTargetPlatformOverride = null;
    appdata.settings['language'] = 'en-US';
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    LocalFavoritesManager().close();
    ReadLaterManager().close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    await temp.delete(recursive: true);
  });

  Future<void> openHome(WidgetTester tester, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: tvTheme(ThemeData()),
        navigatorKey: App.rootNavigatorKey,
        navigatorObservers: [App.rootRouteObserver],
        home: const TvHomePage(),
      ),
    );
    for (var attempt = 0; attempt < 20; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  for (final size in [
    const Size(640, 360),
    const Size(1280, 720),
    const Size(1920, 1080),
  ]) {
    testWidgets('empty TV home and back navigation at $size', (tester) async {
      await openHome(tester, size);
      expect(find.text('No comics'), findsOneWidget);
      expect(find.text('Import Comics'), findsOneWidget);
      expect(find.text('Pair with phone'), findsOneWidget);
      await tester.tap(find.text('Settings'));
      await tester.pumpAndSettle();
      expect(find.text('Pair with phone'), findsOneWidget);
      expect(find.text('Cache'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.text('Continue reading'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'unavailable history remains reachable and removable with a remote',
    (tester) async {
      HistoryManager().addHistory(
        History.fromMap({
          'id': 'lost-book',
          'type': ComicType.local.value,
          'title':
              'A very long comic title that should fit in two lines without overflowing',
          'subtitle': '',
          'cover': '',
          'time': DateTime.now().millisecondsSinceEpoch,
          'ep': 2,
          'page': 4,
        }),
      );
      await openHome(tester, const Size(1280, 720));
      await tester.tap(find.text('History'));
      for (
        var attempt = 0;
        attempt < 20 && find.byType(TvFocusCard).evaluate().isEmpty;
        attempt++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(find.byType(TvFocusCard), findsOneWidget);
      final card = find.byType(TvFocusCard);
      final focus = tester.widget<Focus>(
        find.descendant(of: card, matching: find.byType(Focus)).first,
      );
      Focus.of(
        tester.element(
          find.descendant(of: card, matching: find.byType(Semantics)).first,
        ),
      ).requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
      await tester.pumpAndSettle();
      expect(find.text('Remove history'), findsOneWidget);
      expect(find.text('Read'), findsNothing);
      expect(focus.canRequestFocus, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('TV details show full description with remote scrolling', (
    tester,
  ) async {
    App.isInitialized = true;
    await tester.runAsync(() => TranslationStore().init());
    addTearDown(() {
      App.isInitialized = false;
      App.domain.close();
      TranslationStore().close();
    });
    await tester.runAsync(() async {
      final directory = await Directory(
        '${temp.path}/description-book',
      ).create();
      await File('${directory.path}/cover.png').writeAsBytes(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
        ),
      );
      await LocalManager().add(
        LocalComic(
          id: 'description-book',
          title: 'Description book',
          subtitle: '',
          tags: const [],
          directory: directory.path,
          chapters: null,
          cover: 'cover.png',
          comicType: ComicType.local,
          downloadedChapters: const [],
          createdAt: DateTime(2026),
          description: List.generate(
            45,
            (index) => 'Paragraph $index: read every line with the remote.',
          ).join('\n'),
        ),
      );
    });
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        theme: tvTheme(ThemeData()),
        home: const ComicPage(id: 'description-book', sourceKey: 'local'),
      ),
    );
    for (var attempt = 0; attempt < 30; attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.text('Pre-translate'), findsNothing);
    expect(find.byTooltip('Download'), findsNothing);
    expect(
      find.text('Description'),
      findsOneWidget,
      reason: tester
          .widgetList<Text>(find.byType(Text))
          .map((text) => text.data)
          .join(' | '),
    );
    await tester.ensureVisible(find.text('Description'));
    await tester.tap(find.text('Description'));
    await tester.pumpAndSettle();
    final body = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(SingleChildScrollView),
    );
    final scroll = tester.widget<SingleChildScrollView>(body).controller!;
    expect(scroll.offset, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(scroll.offset, greaterThan(0));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
