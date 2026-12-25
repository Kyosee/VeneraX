import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/home_layout.dart';
import 'package:venera/pages/home_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  late Directory tempDir;

  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    await AppTranslation.init();

    tempDir = Directory.systemTemp.createTempSync('venera-home-edit-back-');
    App.dataPath = tempDir.path;
  });

  setUp(() {
    appdata.settings['holidayEffects'] = false;
    appdata.settings['homeSections'] = [
      for (final section in kHomeSections) {'id': section.id, 'visible': false},
    ];
  });

  tearDownAll(() async {
    for (var attempt = 0; attempt < 20; attempt++) {
      try {
        tempDir.deleteSync(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    }
    tempDir.deleteSync(recursive: true);
  });

  Finder thumbnailSwitch(String id) => find.descendant(
    of: find.byKey(ValueKey('edit-$id')),
    matching: find.byType(SwitchListTile),
  );

  test('legacy layouts and unknown section preferences round-trip', () async {
    const future = {'id': 'future', 'visible': false, 'showThumbnails': false};
    appdata.settings['homeSections'] = [
      {'id': 'local', 'visible': false, 'showThumbnails': false},
      future,
      {'id': 'history', 'visible': true},
    ];
    final layout = normalizeHomeLayout();
    expect(layout[1].id, 'history');
    expect(layout.skip(1).every((section) => section.showThumbnails), isTrue);
    layout.add(layout.removeAt(0).copyWith(visible: true));
    saveHomeLayout(layout);
    await appdata.saveData(false);
    final local = normalizeHomeLayout().last;
    expect(local.id, 'local');
    expect(local.visible, isTrue);
    expect(local.showThumbnails, isFalse);
    expect(appdata.settings['homeSections'].last, future);
    expect(defaultImageFavoritesTabs().first.toJson(), {
      'id': 'tags',
      'visible': true,
    });
  });

  testWidgets('only preview cards have switches, independent of visibility', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1080);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final language = appdata.settings['language'];
    addTearDown(() => appdata.settings['language'] = language);
    appdata.settings['language'] = 'zh-CN';
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    await tester.tap(find.byTooltip('编辑主页'));
    await tester.pumpAndSettle();
    expect(find.text('显示缩略图'), findsNWidgets(5));
    for (final id in [
      'history',
      'readLater',
      'translatedComics',
      'local',
      'collections',
    ]) {
      expect(tester.widget<SwitchListTile>(thumbnailSwitch(id)).value, isTrue);
    }
    final history = thumbnailSwitch('history');
    await tester.tap(history);
    await tester.pumpAndSettle();
    final row = find.byKey(const ValueKey('edit-history'));
    final eye = find.descendant(of: row, matching: find.byType(IconButton));
    await tester.tap(eye);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(history).value, isFalse);
    expect(find.byIcon(Icons.visibility), findsOneWidget);
    await tester.tap(eye);
    await tester.pumpAndSettle();
    final handle = find.descendant(
      of: row,
      matching: find.byIcon(Icons.drag_handle),
    );
    final gesture = await tester.startGesture(tester.getCenter(handle));
    await tester.pump();
    // Cross the next card's midpoint in steps so the list opens the drop gap.
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(const Offset(0, 10));
      await tester.pump(const Duration(milliseconds: 40));
    }
    await gesture.up();
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(history).dy,
      greaterThan(tester.getTopLeft(thumbnailSwitch('readLater')).dy),
    );
    expect(tester.widget<SwitchListTile>(history).value, isFalse);
    expect(
      tester.widget<SwitchListTile>(thumbnailSwitch('readLater')).value,
      isTrue,
    );
    await tester.tap(find.text('恢复默认'));
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(history).value, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('system back exits home edit mode without leaving home (#221)', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(480, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final mainNavigatorKey = GlobalKey<NavigatorState>();
    App.mainNavigatorKey = mainNavigatorKey;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        home: NaviPane(
          paneItems: [
            PaneItemEntry(
              label: 'Home',
              icon: Icons.home_outlined,
              activeIcon: Icons.home,
            ),
          ],
          paneActions: [],
          pageBuilder: (_) => const HomePage(),
          observer: NaviObserver(),
          navigatorKey: mainNavigatorKey,
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Edit Home'));
    await tester.pumpAndSettle();
    expect(find.text('Done'), findsOneWidget);
    await tester.tap(thumbnailSwitch('history'));
    await tester.pumpAndSettle();

    final handled = await tester.runAsync(() async {
      final result = await tester.binding.handlePopRoute();
      await appdata.saveData(false);
      return result;
    });
    await tester.pumpAndSettle();

    expect(handled, isTrue);
    expect(find.byType(HomePage), findsOneWidget);
    expect(find.byTooltip('Edit Home'), findsOneWidget);
    expect(find.text('Done'), findsNothing);
    final history = normalizeHomeLayout().singleWhere(
      (item) => item.id == 'history',
    );
    expect(history.visible, isFalse);
    expect(history.showThumbnails, isFalse);
  });
}
