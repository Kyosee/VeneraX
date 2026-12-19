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
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/follow_update_visibility.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/follow_updates_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final favorites = LocalFavoritesManager();
  const folders = ['First', 'Second'];
  late Directory temp;

  setUpAll(() async {
    temp = Directory.systemTemp.createTempSync('follow-visibility-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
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
    await CacheManager().ready;
    appdata.settings['language'] = 'en-US';
    appdata.settings['comicDisplayMode'] = 'detailed';
    appdata.settings[FollowUpdateScope.foldersKey] = folders;
    appdata.settings[FollowUpdateScope.allFoldersKey] = false;
    App.mainNavigatorKey = App.rootNavigatorKey;
  });

  setUp(() {
    appdata.settings['language'] = 'en-US';
    appdata.settings['blockedWords'] = <String>[];
    appdata.settings['blockedTags'] = <String>[];
    for (final folder in folders) {
      favorites.createFolder(folder);
      favorites.prepareTableForFollowUpdates(folder);
    }
    final cover = 'file://${File('assets/app_icon.png').absolute.path}';
    FavoriteItem book(int i) =>
        FavoriteItem(
            id: 'id$i',
            name: i == 3 ? 'Hidden book' : 'Book $i',
            type: const ComicType(42),
            coverPath: cover,
            author: 'Author',
            tags: i == 3 ? ['genre:fantasy', 'status:completed'] : [],
          )
          ..hasNewUpdate = i < 4
          ..lastUpdateEvent = i < 4 ? [200, 110, 120, 205][i] : null
          ..lastUpdateTime = i < 4 ? '2026-12-${18 - i}' : '2026-10-01';
    favorites.batchCopyFavoritesToFolder(folders.first, [
      for (var i = 0; i < 69; i++) book(i),
    ]);
    favorites.batchCopyFavoritesToFolder(folders.last, [
      book(0),
      for (var i = 69; i < 138; i++) book(i),
    ]);
    expect(favorites.countUpdatesIn(folders), 4);
  });

  tearDown(() async {
    await appdata.saveData(false);
    for (final folder in folders) {
      favorites.deleteFolder(folder);
    }
  });

  tearDownAll(() {
    ComicDetailsCache().close();
    favorites.close();
    HistoryManager().close();
    LocalManager().close();
    JsEngine().dispose();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    App.mainNavigatorKey = null;
    temp.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, {bool desktop = false}) async {
    tester.view.physicalSize = desktop
        ? const Size(1120, 760)
        : const Size(1152, 2376);
    tester.view.devicePixelRatio = desktop ? 1 : 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: const Scaffold(
          body: Column(
            children: [
              SizedBox(
                height: 80,
                child: CustomScrollView(slivers: [FollowUpdatesWidget()]),
              ),
              Expanded(child: FollowUpdatesPage()),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  void checkCount(WidgetTester tester, int count) {
    expect(find.text('138 comics · $count updates'), findsOneWidget);
    expect(find.text('Updates $count'), findsOneWidget);
    expect(
      find.text('$count updates'),
      count == 0 ? findsNothing : findsOneWidget,
    );
    final grids = find.descendant(
      of: find.byType(SliverGridComics),
      matching: find.byType(SliverGrid),
    );
    if (count == 0) {
      expect(grids, findsNothing);
    } else {
      expect(
        tester.widget<SliverGrid>(grids).delegate.estimatedChildCount,
        count,
      );
    }
  }

  test('resumed counts use event time and merge duplicate folder copies', () {
    appdata.settings['blockedWords'] = ['Hidden'];
    expect(
      visibleFollowNotificationCount(
        folders: folders,
        updatedKeys: null,
        updated: 2,
        startedAt: DateTime.fromMillisecondsSinceEpoch(200),
      ),
      1,
    );
  });

  testWidgets('the badge, all tabs and grid follow in-place blocking edits', (
    tester,
  ) async {
    await open(tester);
    checkCount(tester, 4);
    (appdata.settings['blockedWords'] as List).add('Hidden');
    await tester.runAsync(() => appdata.saveData(false));
    await tester.pumpAndSettle();
    checkCount(tester, 3);
    expect(find.text('Unread 137'), findsOneWidget);
    expect(find.text('Ended 0'), findsOneWidget);
    expect(find.text('Hidden book'), findsNothing);
    await tester.tap(find.text('1 hidden'));
    await tester.pumpAndSettle();
    expect(find.text('Hidden book'), findsOneWidget);
    expect(find.text('Hidden'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    favorites.updateTitle('id2', const ComicType(42), 'Hidden too');
    await tester.pump(const Duration(milliseconds: 200));
    await tester.pumpAndSettle();
    checkCount(tester, 2);
    expect(find.text('2 hidden'), findsOneWidget);
    (appdata.settings['blockedWords'] as List).clear();
    await tester.runAsync(() => appdata.saveData(false));
    await tester.pumpAndSettle();
    checkCount(tester, 4);
    expect(find.text('1 hidden'), findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
    'mark all as read preserves hidden updates and their rule details',
    (tester) async {
      appdata.settings['blockedTags'] = ['fantasy'];
      await open(tester);
      checkCount(tester, 3);
      await tester.tap(find.byIcon(Icons.done_all));
      await tester.pumpAndSettle();
      final counts = <int>[];
      void onChanged() => counts.add(favorites.countUpdatesIn(folders));
      favorites.addListener(onChanged);
      addTearDown(() => favorites.removeListener(onChanged));
      var saved = false;
      void onSaved() => saved = true;
      appdata.addListener(onSaved);
      addTearDown(() => appdata.removeListener(onSaved));
      await tester.tap(find.text('Confirm'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 100 && !saved; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(saved, isTrue);
      expect(counts, isNotEmpty);
      expect(counts, everyElement(1));
      checkCount(tester, 0);
      expect(favorites.countUpdatesIn(folders), 1);
      expect(find.byIcon(Icons.done_all), findsNothing);
      await tester.tap(find.text('1 hidden'));
      await tester.pumpAndSettle();
      expect(find.text('Hidden book'), findsOneWidget);
      expect(find.text('fantasy'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      appdata.settings['blockedTags'] = [];
      await tester.pumpAndSettle();
      checkCount(tester, 1);
      expect(find.text('Hidden book'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('malformed imported rules do not break the home badge', (
    tester,
  ) async {
    appdata.settings['blockedWords'] = null;
    appdata.settings['blockedTags'] = 'invalid';
    await open(tester);
    checkCount(tester, 4);
    appdata.settings['blockedTags'] = [42, 'fantasy'];
    await tester.pumpAndSettle();
    checkCount(tester, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('enabling the first rule uses titles refreshed while unfiltered', (
    tester,
  ) async {
    await open(tester);
    favorites.updateTitle('id2', const ComicType(42), 'New title');
    appdata.settings['blockedWords'] = ['New title'];
    await tester.pumpAndSettle();
    checkCount(tester, 3);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final desktop in [false, true]) {
    testWidgets('hidden lists in Chinese, desktop=$desktop', (tester) async {
      appdata.settings['language'] = desktop ? 'zh-TW' : 'zh-CN';
      appdata.settings['blockedWords'] = ['Book', 'Hidden'];
      await open(tester, desktop: desktop);
      expect(find.text('更新 0'), findsOneWidget);
      expect(find.text(desktop ? '已隱藏 4 部' : '已隐藏 4 部'), findsOneWidget);
      expect(
        find.text(desktop ? '此清單中的漫畫均已隱藏' : '此列表中的漫画均已隐藏'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.done_all), findsNothing);
      await tester.tap(find.text(desktop ? '已完結 0' : '已完结 0'));
      await tester.pumpAndSettle();
      expect(find.text(desktop ? '已隱藏 1 部' : '已隐藏 1 部'), findsOneWidget);
      appdata.settings['blockedWords'] = [];
      await tester.pumpAndSettle();
      expect(find.text(desktop ? '已完結 1' : '已完结 1'), findsOneWidget);
      expect(find.text('Hidden book'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
    });
  }
}
