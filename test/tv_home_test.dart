import 'dart:io';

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
import 'package:venera/pages/tv_home_page.dart';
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
}
