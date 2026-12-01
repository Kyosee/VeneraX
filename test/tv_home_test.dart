import 'dart:convert';
import 'dart:io';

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
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/tv/pages/tv_comic_detail_page.dart';
import 'package:venera/tv/pages/tv_shell_page.dart';
import 'package:venera/tv/theme/tv_theme.dart';
import 'package:venera/tv/widgets/tv_comic_card.dart';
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

  // Real database reads only progress inside runAsync.
  Future<void> settle(
    WidgetTester tester, {
    int frames = 20,
    bool Function()? until,
  }) async {
    for (var i = 0; i < frames && !(until?.call() ?? false); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
  }

  Future<void> pumpTv(WidgetTester tester, Size size, Widget home) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: buildTvTheme(ThemeData.dark()),
        navigatorKey: App.rootNavigatorKey,
        navigatorObservers: [App.rootRouteObserver],
        home: home,
      ),
    );
    await settle(tester);
  }

  Future<void> closeTree(WidgetTester tester, String scenario) async {
    expect(tester.takeException(), isNull, reason: scenario);
    await tester.pumpWidget(const SizedBox());
  }

  /// Whether a single control holding [finder] has the focus, rather than a
  /// container around several of them.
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

  Future<void> press(WidgetTester tester, LogicalKeyboardKey key) async {
    await tester.sendKeyEvent(key);
    await tester.pump();
  }

  Future<void> emptyHomeAndBack(WidgetTester tester, Size size) async {
    final at = 'at $size';
    await pumpTv(tester, size, const TvShellPage());
    expect(find.text('No comics'), findsOneWidget, reason: at);
    expect(find.text('Import Comics'), findsOneWidget, reason: at);
    // The welcome card and the top bar both offer LAN setup.
    expect(find.text('LAN Phone Setup'), findsNWidgets(2), reason: at);
    expect(focusHolds(find.text('Home')), isTrue, reason: at);

    // Walking the rail opens every view on the way.
    for (var i = 0; i < 5; i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    await settle(tester, frames: 5);
    expect(focusHolds(find.text('Settings')), isTrue, reason: at);

    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusHolds(find.text('LAN & WebDAV')), isTrue, reason: at);
    // Groups are a scrolling chip row on small screens, a column otherwise.
    final next = size.width < 780
        ? LogicalKeyboardKey.arrowRight
        : LogicalKeyboardKey.arrowDown;
    for (var i = 0; i < 3; i++) {
      await press(tester, next);
      await tester.pumpAndSettle();
    }
    expect(focusHolds(find.text('Cache & Storage')), isTrue, reason: at);

    // Back: content -> rail -> Home, without leaving the app. A narrow
    // rail expands its labels a frame after it takes focus.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(focusHolds(find.text('Settings')), isTrue, reason: at);
    await tester.binding.handlePopRoute();
    await settle(tester, frames: 3);
    expect(find.text('No comics'), findsOneWidget, reason: at);
    expect(focusHolds(find.text('Home')), isTrue, reason: at);
    await closeTree(tester, at);
  }

  Future<void> unavailableHistory(WidgetTester tester) async {
    const scenario = 'unavailable history';
    const title =
        'A very long comic title that should fit in two lines without overflowing';
    HistoryManager().addHistory(
      History.fromMap({
        'id': 'lost-book',
        'type': ComicType.local.value,
        'title': title,
        'subtitle': '',
        'cover': '',
        'time': DateTime.now().millisecondsSinceEpoch,
        'ep': 2,
        'page': 4,
      }),
    );
    await pumpTv(tester, const Size(1280, 720), const TvShellPage());

    // A pointer tap only selects the tab; the remote then enters it.
    await tester.tap(find.text('History'));
    await settle(
      tester,
      until: () => find.byType(TvComicCard).evaluate().isNotEmpty,
    );
    expect(find.byType(TvComicCard), findsOneWidget, reason: scenario);
    expect(focusHolds(find.text('History')), isTrue, reason: scenario);
    await press(tester, LogicalKeyboardKey.arrowRight);
    expect(focusHolds(find.text(title)), isTrue, reason: scenario);

    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    await tester.pumpAndSettle();
    expect(find.text('Remove history'), findsOneWidget, reason: scenario);
    expect(find.text('Read'), findsNothing, reason: scenario);
    expect(find.text('Continue'), findsNothing, reason: scenario);
    expect(find.text('Details'), findsNothing, reason: scenario);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Remove history'), findsNothing, reason: scenario);
    expect(focusHolds(find.text(title)), isTrue, reason: scenario);
    await closeTree(tester, scenario);
  }

  Future<void> descriptionDrawer(WidgetTester tester) async {
    const scenario = 'description drawer';
    App.isInitialized = true;
    addTearDown(() {
      App.isInitialized = false;
      App.domain.close();
    });
    final description = List.generate(
      45,
      (index) => 'Paragraph $index: read every line with the remote.',
    ).join('\n');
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
          description: description,
        ),
      );
    });
    await pumpTv(
      tester,
      const Size(1280, 720),
      const TvComicDetailPage(id: 'description-book', sourceKey: 'local'),
    );
    expect(focusHolds(find.text('Read')), isTrue, reason: scenario);
    for (var i = 0; i < 4 && !focusHolds(find.text('Description')); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusHolds(find.text('Description')), isTrue, reason: scenario);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();

    // The page keeps a short preview; the drawer holds the full text.
    final fullText = find.text(description).last;
    final scroll = tester
        .widget<SingleChildScrollView>(
          find
              .ancestor(
                of: fullText,
                matching: find.byType(SingleChildScrollView),
              )
              .first,
        )
        .controller!;
    expect(scroll.offset, 0, reason: scenario);
    expect(focusHolds(fullText), isTrue, reason: scenario);
    await press(tester, LogicalKeyboardKey.arrowDown);
    expect(scroll.offset, greaterThan(0), reason: scenario);

    // Past the end, Down hands focus to Close instead of trapping it.
    for (var i = 0; i < 10 && !focusHolds(find.text('Close')); i++) {
      await press(tester, LogicalKeyboardKey.arrowDown);
    }
    expect(focusHolds(find.text('Close')), isTrue, reason: scenario);
    expect(scroll.offset, scroll.position.maxScrollExtent, reason: scenario);
    await press(tester, LogicalKeyboardKey.arrowUp);
    expect(focusHolds(fullText), isTrue, reason: scenario);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Close'), findsNothing, reason: scenario);
    expect(focusHolds(find.text('Description')), isTrue, reason: scenario);
    await closeTree(tester, scenario);
  }

  // One test on purpose: database reads chain on one queue, and a test's
  // fake-async zone never runs again once it ends, so the reads of a second
  // testWidgets would wait forever.
  testWidgets('TV shell, history and details work with a remote', (
    tester,
  ) async {
    for (final size in const [
      Size(640, 360),
      Size(1280, 720),
      Size(1920, 1080),
    ]) {
      await emptyHomeAndBack(tester, size);
    }
    await unavailableHistory(tester);
    await descriptionDrawer(tester);
  });
}
