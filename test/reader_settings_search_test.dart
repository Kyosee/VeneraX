import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/tap_grid.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temporary;
  setUpAll(() async {
    temporary = Directory.systemTemp.createTempSync('reader-settings-search-');
    App.dataPath = temporary.path;
    await AppTranslation.init();
  });
  tearDownAll(() async {
    await appdata.saveData(false);
    temporary.deleteSync(recursive: true);
  });
  setUp(() {
    appdata.settings['language'] = 'en-US';
    appdata.settings['deviceId'] = 'search-test';
    appdata.settings['deviceSpecificSettings'] = <String, dynamic>{};
    appdata.settings['comicSpecificSettings'] = <String, dynamic>{};
    appdata.settings['readerMode'] = 'galleryLeftToRight';
    appdata.settings['adaptiveReading'] = false;
    appdata.settings['readerNightMode'] = false;
    appdata.settings['readerNightModeFollowSystem'] = false;
    appdata.settings['showPageNumberInReader'] = true;
    appdata.settings['longPressAction'] = 'menu';
    appdata.settings['imageMenuHaptics'] = true;
    appdata.settings['enableTapToTurnPages'] = true;
    appdata.settings['reverseTapToTurnPages'] = false;
    appdata.settings['enableCustomTapZones'] = false;
    appdata.settings['tapZoneTop'] = 'prev';
    appdata.settings['tapZoneBottom'] = 'next';
    appdata.settings['tapZoneLeft'] = 'none';
    appdata.settings['tapZoneRight'] = 'none';
    appdata.settings[TapGridProfile.settingKey] = '';
  });

  Future<void> open(
    WidgetTester tester, {
    void Function(String)? onChanged,
  }) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderSettings(
            showSearch: true,
            comicId: 'comic',
            comicSource: 'source',
            onChanged: onChanged,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> search(WidgetTester tester, String query) async {
    await tester.enterText(find.byType(TextField), query);
    await tester.pumpAndSettle();
  }

  Future<void> select(WidgetTester tester, String title) async {
    await tester.tap(find.byKey(ValueKey('settings-result-$title')));
    await tester.pumpAndSettle();
  }

  for (final (locale, description) in [
    ('en-US', 'Sharpen blurry images or adjust clarity at render time'),
    ('zh-CN', '在渲染时锐化模糊图像或调整清晰度'),
    ('zh-TW', '在算圖時銳化模糊圖像或調整清晰度'),
  ]) {
    testWidgets('image enhancement shows its description in $locale', (
      tester,
    ) async {
      appdata.settings['language'] = locale;
      await open(tester);
      final section = find.text('Image processing / enhancement'.tl);
      await tester.ensureVisible(section);
      await tester.pumpAndSettle();
      await tester.tap(section);
      await tester.pumpAndSettle();
      expect(find.text(description), findsOneWidget);
    });
  }

  testWidgets(
    'desktop search omits image menu vibration',
    (tester) async {
      await open(tester);
      await search(tester, 'long press');
      expect(
        find.byKey(
          const ValueKey('settings-result-Vibrate on image long press'),
        ),
        findsNothing,
      );
      await select(tester, 'Long press action');
      expect(find.text('Vibrate on image long press'), findsNothing);
    },
    variant: TargetPlatformVariant({
      TargetPlatform.windows,
      TargetPlatform.macOS,
      TargetPlatform.linux,
    }),
  );

  for (final scope in ['global', 'device', 'comic']) {
    testWidgets('image menu vibration edits the $scope scope', (tester) async {
      if (scope != 'global') {
        appdata.settings.setEnabledDeviceSpecificSettings(true);
      }
      if (scope == 'comic') {
        appdata.settings.setEnabledComicSpecificSettings(
          'comic',
          'source',
          true,
        );
      }
      await open(tester);
      await search(tester, 'vibration');
      await select(tester, 'Vibrate on image long press');
      final toggle = find.descendant(
        of: find.widgetWithText(ListTile, 'Vibrate on image long press'),
        matching: find.byType(Switch),
      );
      expect(tester.widget<Switch>(toggle).value, isTrue);
      await tester.runAsync(() async {
        await tester.tap(toggle);
        await appdata.saveData(false);
      });
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(toggle).value, isFalse);
      expect(
        appdata.settings.getReaderSetting(
          'comic',
          'source',
          'imageMenuHaptics',
        ),
        isFalse,
      );
      expect(appdata.settings['imageMenuHaptics'], scope != 'global');
      expect(
        appdata.settings.getDeviceReaderSetting('imageMenuHaptics'),
        scope == 'comic',
      );
    });

    testWidgets('long press action edits the $scope scope', (tester) async {
      if (scope != 'global') {
        appdata.settings.setEnabledDeviceSpecificSettings(true);
        appdata.settings.setDeviceReaderSetting('longPressAction', 'none');
      }
      if (scope == 'comic') {
        appdata.settings.setEnabledComicSpecificSettings(
          'comic',
          'source',
          true,
        );
      }
      final changed = <String>[];
      await open(tester, onChanged: changed.add);
      await search(tester, 'Long press action');
      await select(tester, 'Long press action');
      expect(find.text('Long press zoom position'), findsNothing);
      expect(
        find.text(scope == 'global' ? 'Image actions' : 'Not enable'),
        findsOneWidget,
      );
      await tester.runAsync(() async {
        await tester.tap(find.widgetWithText(ListTile, 'Long press action'));
      });
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('Zoom image').last);
        await appdata.saveData(false);
      });
      await tester.pumpAndSettle();
      expect(
        appdata.settings.getReaderSetting('comic', 'source', 'longPressAction'),
        'zoom',
      );
      expect(
        appdata.settings['longPressAction'],
        scope == 'global' ? 'zoom' : 'menu',
      );
      if (scope == 'comic') {
        expect(
          appdata.settings.getDeviceReaderSetting('longPressAction'),
          'none',
        );
      }
      expect(find.text('Long press zoom position'), findsOneWidget);
      expect(find.text('Vibrate on image long press'), findsNothing);
      expect(changed, ['longPressAction']);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  for (final locale in ['en-US', 'zh-CN', 'zh-TW']) {
    testWidgets('hidden image vibration links to long press in $locale', (
      tester,
    ) async {
      appdata.settings['language'] = locale;
      appdata.settings['longPressAction'] = 'none';
      await open(tester);
      await search(tester, 'Vibrate on image long press'.tl);
      await select(tester, 'Vibrate on image long press');
      expect(find.text('Long press action'.tl).hitTestable(), findsOneWidget);
      expect(find.text('Vibrate on image long press'.tl), findsNothing);
      expect(appdata.settings['longPressAction'], 'none');
    });

    testWidgets('hidden long press zoom option links to action in $locale', (
      tester,
    ) async {
      appdata.settings['language'] = locale;
      await open(tester);
      await search(tester, 'Long press zoom position'.tl);
      await select(tester, 'Long press zoom position');
      expect(find.text('Long press action'.tl).hitTestable(), findsOneWidget);
      expect(find.text('Image actions'.tl), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-search-highlight')),
        findsOneWidget,
      );
      expect(appdata.settings['longPressAction'], 'menu');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('search stays at the top, scopes results and clears', (
    tester,
  ) async {
    await open(tester);
    await tester.drag(find.byType(Scrollable).first, const Offset(0, -600));
    await tester.pumpAndSettle();
    expect(find.byType(TextField).hitTestable(), findsOneWidget);
    await search(tester, '  NIGHT MODE  ');
    expect(
      find.byKey(const ValueKey('settings-result-Night mode')),
      findsOneWidget,
    );
    await search(tester, 'Proxy');
    expect(find.text('No matching settings'), findsOneWidget);
    await tester.tap(find.byTooltip('Clear'));
    await tester.pumpAndSettle();
    expect(find.text('Enable comic specific settings'), findsOneWidget);
    expect(find.text('No matching settings'), findsNothing);
    expect(find.text('Enable device specific settings'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final locale in ['en-US', 'zh-CN', 'zh-TW']) {
    testWidgets('localized search reveals a hidden prerequisite in $locale', (
      tester,
    ) async {
      appdata.settings['language'] = locale;
      await open(tester);
      await search(tester, 'Night mode intensity'.tl);
      await select(tester, 'Night mode intensity');
      expect(find.text('Night mode'.tl).hitTestable(), findsOneWidget);
      expect(
        find.byKey(const ValueKey('settings-search-highlight')),
        findsOneWidget,
      );
      expect(
        find.text(
          'This option is unavailable in the current mode. Check the related controls below.'
              .tl,
        ),
        findsOneWidget,
      );
      expect(appdata.settings['readerNightMode'], isFalse);
      expect(find.byType(TextField).hitTestable(), findsOneWidget);
      await search(tester, 'Split wide pages'.tl);
      await select(tester, 'Split wide pages');
      expect(find.text('Split wide pages'.tl).hitTestable(), findsOneWidget);
      await search(tester, 'Paged comic reading mode'.tl);
      await select(tester, 'Paged comic reading mode');
      expect(
        find.text('Adaptive reading mode'.tl).hitTestable(),
        findsOneWidget,
      );
      expect(appdata.settings['adaptiveReading'], isFalse);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('result edits the current comic and calls the reader callback', (
    tester,
  ) async {
    appdata.settings.setEnabledComicSpecificSettings('comic', 'source', true);
    final changed = <String>[];
    await open(tester, onChanged: changed.add);
    await search(tester, 'Show Page Number');
    await select(tester, 'Show Page Number');
    final row = find.ancestor(
      of: find.text('Show Page Number'),
      matching: find.byType(ListTile),
    );
    await tester.runAsync(() async {
      await tester.tap(find.descendant(of: row, matching: find.byType(Switch)));
      await appdata.saveData(false);
    });
    await tester.pumpAndSettle();
    expect(
      appdata.settings.getReaderSetting(
        'comic',
        'source',
        'showPageNumberInReader',
      ),
      isFalse,
    );
    expect(appdata.settings['showPageNumberInReader'], isTrue);
    expect(changed, ['showPageNumberInReader']);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  final gridToggle = find.byKey(const ValueKey('tap-grid-enabled'));

  Finder gridCell(int index) => find.byKey(ValueKey('tap-grid-cell-$index'));

  Finder gridChoice(TapGridAction action) => find.byWidgetPredicate(
    (widget) =>
        widget is PopupMenuItem<TapGridAction> && widget.value == action,
  );

  TapGridProfile effectiveGrid() => TapGridProfile.parse(
    appdata.settings.getReaderSetting(
      'comic',
      'source',
      TapGridProfile.settingKey,
    ),
  )!;

  Future<void> tapAndSave(WidgetTester tester, Finder target) async {
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(target);
      await appdata.saveData(false);
    });
    await tester.pumpAndSettle();
  }

  Future<void> chooseCell(
    WidgetTester tester,
    int index,
    TapGridAction action,
  ) async {
    await tester.ensureVisible(gridCell(index));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(gridCell(index)));
    await tester.pumpAndSettle();
    final choice = gridChoice(action);
    expect(tester.widget<PopupMenuItem<TapGridAction>>(choice).enabled, isTrue);
    await tapAndSave(tester, choice);
  }

  testWidgets('tap grid search, preset, validation and inactive legacy mode', (
    tester,
  ) async {
    appdata.settings['enableTapToTurnPages'] = false;
    appdata.settings['enableCustomTapZones'] = true;
    appdata.settings['tapZoneTop'] = 'none';
    final changes = <String>[];
    await open(tester, onChanged: changes.add);
    await search(tester, '防誤觸');
    await select(tester, 'Custom tap grid');
    expect(gridToggle.hitTestable(), findsOneWidget);
    expect(tester.widget<Switch>(gridToggle).value, isFalse);
    expect(find.text('Page turn mode'), findsOneWidget);

    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().enabled, isTrue);
    expect(effectiveGrid().actions, TapGridProfile.antiAccidental().actions);
    expect(find.text('Page turn mode'), findsNothing);
    for (var i = 0; i < 9; i++) {
      expect(gridCell(i), findsOneWidget);
    }

    await tester.ensureVisible(gridCell(4));
    await tester.pumpAndSettle();
    await tester.runAsync(() => tester.tap(gridCell(4)));
    await tester.pumpAndSettle();
    for (final action in [
      TapGridAction.prev,
      TapGridAction.next,
      TapGridAction.none,
    ]) {
      expect(
        tester.widget<PopupMenuItem<TapGridAction>>(gridChoice(action)).enabled,
        isFalse,
      );
    }
    await tapAndSave(tester, gridChoice(TapGridAction.toolbar));
    expect(effectiveGrid().actions, TapGridProfile.antiAccidental().actions);

    await chooseCell(tester, 0, TapGridAction.toolbar);
    await chooseCell(tester, 4, TapGridAction.next);
    expect(effectiveGrid().actions[0], TapGridAction.toolbar);
    expect(effectiveGrid().actions[4], TapGridAction.next);
    final customized = effectiveGrid().actions;

    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().enabled, isFalse);
    expect(effectiveGrid().actions, customized);
    expect(gridCell(0), findsOneWidget);
    await tester.ensureVisible(gridCell(0));
    await tester.pumpAndSettle();
    expect(gridCell(0).hitTestable(), findsOneWidget);
    expect(appdata.settings['enableTapToTurnPages'], isFalse);
    expect(appdata.settings['enableCustomTapZones'], isTrue);
    expect(appdata.settings['tapZoneTop'], 'none');

    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().actions, customized);
    await tapAndSave(tester, find.text('Anti-accidental tap preset'));
    expect(effectiveGrid().actions, TapGridProfile.antiAccidental().actions);

    await chooseCell(tester, 0, TapGridAction.prev);
    await tapAndSave(tester, find.text('Restore default grid'));
    expect(effectiveGrid().actions, TapGridProfile.antiAccidental().actions);
    expect(changes, isNotEmpty);
    expect(changes.toSet(), {TapGridProfile.settingKey});

    await search(tester, 'Page turn mode');
    await select(tester, 'Page turn mode');
    expect(gridToggle.hitTestable(), findsOneWidget);
    expect(
      find.text(
        'This option is unavailable in the current mode. Check the related controls below.',
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (name, viewSize, scale, brightness, sidebar) in [
    ('narrow large text', const Size(320, 860), 1.8, Brightness.light, false),
    ('phone dark', const Size(390, 860), 1.0, Brightness.dark, false),
    ('landscape', const Size(800, 500), 1.0, Brightness.light, false),
    (
      'desktop reader sidebar',
      const Size(1600, 900),
      1.0,
      Brightness.dark,
      true,
    ),
  ]) {
    testWidgets('tap grid is a contiguous and reachable preview: $name', (
      tester,
    ) async {
      final profile = TapGridProfile.antiAccidental()
          .withAction(0, TapGridAction.prev)!
          .withAction(8, TapGridAction.next)!;
      appdata.settings[TapGridProfile.settingKey] = profile.encode();
      appdata.settings['readerMode'] = 'continuousTopToBottom';
      tester.view.physicalSize = viewSize;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      const settings = ReaderSettings(
        section: 'Gesture settings',
        comicId: 'comic',
        comicSource: 'source',
      );
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: brightness),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(
              context,
            ).copyWith(textScaler: TextScaler.linear(scale)),
            child: child!,
          ),
          home: Scaffold(
            body: sidebar
                ? Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showSideBar(
                        context,
                        const ReaderSettingsPanel(child: settings),
                        width: 400,
                        addBottomPadding: false,
                      ),
                      child: const Text('Open grid settings'),
                    ),
                  )
                : settings,
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (sidebar) {
        await tester.tap(find.text('Open grid settings'));
        await tester.pumpAndSettle();
      }

      final preview = find.byKey(const ValueKey('tap-grid-preview'));
      expect(preview, findsOneWidget);
      await tester.ensureVisible(preview);
      await tester.pumpAndSettle();
      final frame = tester.getRect(preview);
      final artwork = find.descendant(
        of: preview,
        matching: find.byType(Image),
      );
      expect(artwork, findsOneWidget);
      final image = tester.widget<Image>(artwork);
      expect(image.image, isA<AssetImage>());
      expect(
        (image.image as AssetImage).assetName,
        'assets/reader/tap_grid_preview.webp',
      );
      expect(image.fit, BoxFit.cover);
      expect(image.excludeFromSemantics, isTrue);
      expect(tester.getRect(artwork), frame);
      final cells = List.generate(9, (index) {
        expect(gridCell(index), findsOneWidget);
        return tester.getRect(gridCell(index));
      });
      final union = cells.reduce((a, b) => a.expandToInclude(b));
      // A thin outline may surround the grid, but the cells must occupy the
      // same single reading surface rather than nine separated buttons.
      expect(union.left, closeTo(frame.left, 2));
      expect(union.top, closeTo(frame.top, 2));
      expect(union.right, closeTo(frame.right, 2));
      expect(union.bottom, closeTo(frame.bottom, 2));
      for (var index = 0; index < 9; index++) {
        final row = index ~/ 3;
        final col = index % 3;
        final cell = cells[index];
        expect(cell.left, closeTo(union.left + col * union.width / 3, 1));
        expect(cell.top, closeTo(union.top + row * union.height / 3, 1));
        expect(cell.width, closeTo(union.width / 3, 1));
        expect(cell.height, closeTo(union.height / 3, 1));
        expect(cell.width, greaterThanOrEqualTo(48));
        expect(cell.height, greaterThanOrEqualTo(48));
        expect(tapGridIndex(cell.center - union.topLeft, union.size), index);

        await tester.ensureVisible(gridCell(index));
        await tester.pumpAndSettle();
        expect(gridCell(index).hitTestable(), findsOneWidget);
      }

      // Editing the bottom-right sector goes to that same configured action,
      // including on narrow screens or inside the reader's desktop sidebar.
      await chooseCell(tester, 8, TapGridAction.none);
      expect(effectiveGrid().actions[8], TapGridAction.none);
      expect(effectiveGrid().actions[0], TapGridAction.prev);
      expect(effectiveGrid().actions[4], TapGridAction.toolbar);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'tap grid exposes full action semantics and opens a cell by keyboard',
    (tester) async {
      final semantics = tester.ensureSemantics();
      try {
        appdata.settings[TapGridProfile.settingKey] =
            TapGridProfile.antiAccidental()
                .withAction(0, TapGridAction.prev)!
                .withAction(8, TapGridAction.next)!
                .encode();

        await open(tester);
        await search(tester, 'Custom tap grid');
        await select(tester, 'Custom tap grid');

        final descriptions = [
          '1: Previous page',
          '2: No action',
          '3: No action',
          '4: No action',
          '5: Toggle toolbar',
          '6: No action',
          '7: No action',
          '8: No action',
          '9: Next page',
        ];
        for (var index = 0; index < 9; index++) {
          await tester.ensureVisible(gridCell(index));
          await tester.pumpAndSettle();
          final tooltip = find.descendant(
            of: gridCell(index),
            matching: find.byTooltip(descriptions[index]),
          );
          expect(tooltip, findsOneWidget);
          expect(
            tester.getSemantics(tooltip).getSemanticsData().tooltip,
            descriptions[index],
          );
        }

        final ink = find.descendant(
          of: gridCell(8),
          matching: find.byType(Ink),
        );
        expect(ink, findsOneWidget);
        final focus = Focus.of(tester.element(ink));
        focus.requestFocus();
        await tester.pump();
        expect(focus.hasFocus, isTrue);
        await tester.runAsync(
          () => tester.sendKeyEvent(LogicalKeyboardKey.enter),
        );
        await tester.pumpAndSettle();
        expect(gridChoice(TapGridAction.none), findsOneWidget);
        await tapAndSave(tester, gridChoice(TapGridAction.none));
        expect(effectiveGrid().actions[8], TapGridAction.none);
        expect(effectiveGrid().actions[4], TapGridAction.toolbar);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      } finally {
        semantics.dispose();
      }
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  for (final scope in ['global', 'device', 'comic']) {
    testWidgets(
      'tap grid $scope first enable and restore use scoped defaults',
      (tester) async {
        const key = TapGridProfile.settingKey;
        appdata.settings['readerMode'] = 'galleryLeftToRight';
        if (scope != 'global') {
          appdata.settings.setEnabledDeviceSpecificSettings(true);
          appdata.settings.setDeviceReaderSetting(
            'readerMode',
            'continuousTopToBottom',
          );
          appdata.settings.setDeviceReaderSetting(
            'reverseTapToTurnPages',
            true,
          );
        }
        if (scope == 'comic') {
          appdata.settings.setEnabledComicSpecificSettings(
            'comic',
            'source',
            true,
          );
          appdata.settings.setReaderSetting(
            'comic',
            'source',
            'readerMode',
            'galleryRightToLeft',
          );
          appdata.settings.setReaderSetting(
            'comic',
            'source',
            'reverseTapToTurnPages',
            false,
          );
        }
        final expected = switch (scope) {
          'global' => 'on:prev,prev,next,prev,toolbar,next,prev,next,next',
          'device' => 'on:next,next,next,next,toolbar,prev,prev,prev,prev',
          _ => 'on:next,prev,prev,next,toolbar,prev,next,next,prev',
        };
        await open(tester);
        await search(tester, 'Custom tap grid');
        await select(tester, 'Custom tap grid');
        expect(tester.widget<Switch>(gridToggle).value, isFalse);

        await tapAndSave(tester, gridToggle);
        expect(effectiveGrid().encode(), expected);
        expect(tester.widget<Switch>(gridToggle).value, isTrue);
        await tapAndSave(tester, find.text('Anti-accidental tap preset'));
        expect(
          effectiveGrid().encode(),
          TapGridProfile.antiAccidental().encode(),
        );
        await tapAndSave(tester, find.text('Restore default grid'));
        expect(effectiveGrid().encode(), expected);
        expect(appdata.settings[key], scope == 'global' ? expected : '');
        if (scope != 'global') {
          expect(
            appdata.settings.getDeviceReaderSetting(key),
            scope == 'device' ? expected : '',
          );
        }
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      },
    );
  }

  const inactivePreviewNotice =
      'Grid preview is not active. Turn it on or edit a region to use this layout.';

  testWidgets(
    'editing a visible inactive preview explicitly enables the grid',
    (tester) async {
      const key = TapGridProfile.settingKey;
      appdata.settings['enableTapToTurnPages'] = false;
      appdata.settings['enableCustomTapZones'] = true;
      final changes = <String>[];
      await open(tester, onChanged: changes.add);
      await search(tester, 'Custom tap grid');
      await select(tester, 'Custom tap grid');
      expect(tester.widget<Switch>(gridToggle).value, isFalse);
      expect(find.text(inactivePreviewNotice), findsOneWidget);
      expect(appdata.settings[key], '');
      expect(changes, isEmpty);
      for (var index = 0; index < 9; index++) {
        expect(gridCell(index), findsOneWidget);
      }
      await chooseCell(tester, 0, TapGridAction.prev);
      expect(
        effectiveGrid().encode(),
        TapGridProfile.antiAccidental()
            .withAction(0, TapGridAction.prev)!
            .encode(),
      );
      expect(tester.widget<Switch>(gridToggle).value, isTrue);
      expect(find.text(inactivePreviewNotice), findsNothing);
      expect(appdata.settings['enableTapToTurnPages'], isFalse);
      expect(appdata.settings['enableCustomTapZones'], isTrue);
      expect(changes, [key]);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('selecting a preset from the inactive preview enables it', (
    tester,
  ) async {
    const key = TapGridProfile.settingKey;
    await open(tester);
    await search(tester, 'Custom tap grid');
    await select(tester, 'Custom tap grid');
    expect(tester.widget<Switch>(gridToggle).value, isFalse);
    expect(appdata.settings[key], '');
    await tapAndSave(tester, find.text('Anti-accidental tap preset'));
    expect(effectiveGrid().encode(), TapGridProfile.antiAccidental().encode());
    expect(tester.widget<Switch>(gridToggle).value, isTrue);
    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().enabled, isFalse);
    await tapAndSave(tester, find.text('Restore default grid'));
    expect(
      effectiveGrid().encode(),
      TapGridProfile.defaults('galleryLeftToRight').encode(),
    );
    expect(tester.widget<Switch>(gridToggle).value, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  const legacyNotice =
      'Your previous edge settings are still active. Enabling the grid changes the region boundaries; turning it off restores them.';
  const legacyTitles = [
    'Custom tap-to-turn zones',
    'Top edge tap',
    'Bottom edge tap',
    'Left edge tap',
    'Right edge tap',
  ];

  for (final scope in ['global', 'device', 'comic']) {
    testWidgets('legacy edge settings migrate explicitly in the $scope scope', (
      tester,
    ) async {
      const key = TapGridProfile.settingKey;
      // Use distinct inherited defaults so the conversion must read
      // effective edge values in the active settings scope.
      final legacy = <String, dynamic>{
        'enableCustomTapZones': true,
        'tapZoneTop': 'none',
        'tapZoneBottom': 'next',
        'tapZoneLeft': 'prev',
        'tapZoneRight': 'none',
      };
      if (scope != 'global') {
        appdata.settings.setEnabledDeviceSpecificSettings(true);
      }
      if (scope == 'comic') {
        appdata.settings.setEnabledComicSpecificSettings(
          'comic',
          'source',
          true,
        );
      }
      for (final entry in legacy.entries) {
        switch (scope) {
          case 'global':
            appdata.settings[entry.key] = entry.value;
          case 'device':
            appdata.settings.setDeviceReaderSetting(entry.key, entry.value);
          case 'comic':
            appdata.settings.setReaderSetting(
              'comic',
              'source',
              entry.key,
              entry.value,
            );
        }
      }
      const expected =
          'on:prev,toolbar,toolbar,prev,toolbar,toolbar,next,next,next';
      await open(tester);
      await search(tester, 'Custom tap grid');
      await select(tester, 'Custom tap grid');
      expect(tester.widget<Switch>(gridToggle).value, isFalse);
      expect(find.text(legacyNotice), findsOneWidget);
      for (final title in legacyTitles) {
        expect(find.text(title), findsNothing);
      }
      expect(appdata.settings.getReaderSetting('comic', 'source', key), '');

      await tapAndSave(tester, gridToggle);
      expect(effectiveGrid().encode(), expected);
      expect(find.text(legacyNotice), findsNothing);
      expect(appdata.settings[key], scope == 'global' ? expected : '');
      if (scope != 'global') {
        expect(
          appdata.settings.getDeviceReaderSetting(key),
          scope == 'device' ? expected : '',
        );
      }
      // Keep a customized diagram if the user disables and re-enables it.
      await chooseCell(tester, 0, TapGridAction.none);
      final customized = effectiveGrid().encode();
      await tapAndSave(tester, gridToggle);
      expect(effectiveGrid().enabled, isFalse);
      expect(find.text(legacyNotice), findsOneWidget);
      for (final entry in legacy.entries) {
        expect(
          appdata.settings.getReaderSetting('comic', 'source', entry.key),
          entry.value,
        );
      }
      await tapAndSave(tester, gridToggle);
      expect(effectiveGrid().encode(), customized);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('a previously saved disabled grid wins over old edge settings', (
    tester,
  ) async {
    const key = TapGridProfile.settingKey;
    final saved = TapGridProfile.antiAccidental().withEnabled(false);
    appdata.settings[key] = saved.encode();
    appdata.settings['enableCustomTapZones'] = true;
    await open(tester);
    await search(tester, 'Custom tap grid');
    await select(tester, 'Custom tap grid');
    expect(find.text(legacyNotice), findsOneWidget);
    expect(effectiveGrid().encode(), saved.encode());
    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().encode(), saved.withEnabled(true).encode());
    expect(appdata.settings['enableCustomTapZones'], isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final (locale, query) in [
    ('en-US', 'Top edge tap'),
    ('zh-CN', '点击顶部区域'),
    ('zh-TW', '點擊頂部區域'),
  ]) {
    testWidgets('legacy search aliases open only the grid in $locale', (
      tester,
    ) async {
      appdata.settings['language'] = locale;
      appdata.settings['enableCustomTapZones'] = true;
      await open(tester);
      await search(tester, query);
      expect(
        find.byKey(const ValueKey('settings-result-Custom tap grid')),
        findsOneWidget,
      );
      for (final title in legacyTitles) {
        expect(find.byKey(ValueKey('settings-result-$title')), findsNothing);
      }
      await select(tester, 'Custom tap grid');
      expect(gridToggle.hitTestable(), findsOneWidget);
      expect(find.text(legacyNotice.tl), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('saved grid stays unchanged until explicit restore', (
    tester,
  ) async {
    const key = TapGridProfile.settingKey;
    const original = 'on:prev,prev,prev,toolbar,toolbar,toolbar,next,next,next';
    const updated = 'on:prev,prev,prev,prev,toolbar,next,next,next,next';
    appdata.settings['readerMode'] = 'continuousTopToBottom';
    appdata.settings[key] = original;
    await open(tester);
    await search(tester, 'Custom tap grid');
    await select(tester, 'Custom tap grid');
    expect(effectiveGrid().encode(), original);

    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().encode(), original.replaceFirst('on:', 'off:'));
    await tapAndSave(tester, gridToggle);
    expect(effectiveGrid().encode(), original);

    await tapAndSave(tester, find.text('Restore default grid'));
    expect(effectiveGrid().encode(), updated);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final scope in ['device', 'comic']) {
    testWidgets('tap grid $scope override preserves and restores inheritance', (
      tester,
    ) async {
      const key = TapGridProfile.settingKey;
      final global = TapGridProfile.defaults('galleryLeftToRight').encode();
      final device = TapGridProfile.antiAccidental().encode();
      appdata.settings[key] = global;
      appdata.settings.setEnabledDeviceSpecificSettings(true);
      if (scope == 'comic') {
        appdata.settings.setDeviceReaderSetting(key, device);
        appdata.settings.setEnabledComicSpecificSettings(
          'comic',
          'source',
          true,
        );
      }
      final inherited = scope == 'comic' ? device : global;
      await open(tester);
      await search(tester, 'Custom tap grid');
      await select(tester, 'Custom tap grid');
      expect(effectiveGrid().encode(), inherited);

      await tapAndSave(tester, gridToggle);
      expect(effectiveGrid().enabled, isFalse);
      expect(appdata.settings[key], global);
      expect(
        appdata.settings.getDeviceReaderSetting(key),
        scope == 'comic' ? device : effectiveGrid().encode(),
      );

      final reset = find.descendant(
        of: find.ancestor(of: gridToggle, matching: find.byType(ListTile)),
        matching: find.byTooltip('Use inherited value'),
      );
      expect(reset, findsOneWidget);
      await tapAndSave(tester, reset);
      expect(effectiveGrid().encode(), inherited);
      expect(tester.widget<Switch>(gridToggle).value, isTrue);
      expect(reset, findsNothing);
      expect(appdata.settings[key], global);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets(
    'search finds grouped settings and preserves translation context',
    (tester) async {
      await open(tester);
      await search(tester, 'Gesture settings');
      expect(
        find.byKey(const ValueKey('settings-result-Custom tap grid')),
        findsOneWidget,
      );
      await search(tester, 'AI Translation');
      await select(tester, 'AI Translation');
      await tester.tap(find.text('AI Translation'));
      await tester.pumpAndSettle();
      final translation = tester
          .widgetList<ReaderSettings>(find.byType(ReaderSettings))
          .last;
      expect(translation.translationOnly, isTrue);
      expect(translation.comicId, 'comic');
      expect(translation.comicSource, 'source');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final viaLanguages in [false, true]) {
    testWidgets(
      'model management reports changes through the language shortcut: $viaLanguages',
      (tester) async {
        const key = TranslationConfig.bubbleEnhancementKey;
        final previous = appdata.settings[key];
        addTearDown(() => appdata.settings[key] = previous);
        final changed = <String>[];
        await open(tester, onChanged: changed.add);
        await search(tester, 'AI Translation');
        await select(tester, 'AI Translation');
        await tester.tap(find.text('AI Translation'));
        await tester.pumpAndSettle();
        final section = find.text('Models & languages');
        await tester.ensureVisible(section);
        await tester.pumpAndSettle();
        await tester.tap(section);
        await tester.pumpAndSettle();
        final models = find.widgetWithText(
          ListTile,
          viaLanguages ? 'Custom languages' : 'Model management',
        );
        await tester.ensureVisible(models);
        await tester.pumpAndSettle();
        await tester.tap(
          find.descendant(of: models, matching: find.text('Manage')),
        );
        await tester.pumpAndSettle();
        if (viaLanguages) {
          await tester.tap(find.widgetWithText(ListTile, 'Model management'));
          await tester.pumpAndSettle();
        }
        expect(find.byType(TranslationModelsPage), findsOneWidget);
        appdata.settings[key] = !TranslationConfig.bubbleEnhancementEnabled;
        expect(changed, isEmpty);
        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.byType(TranslationModelsPage), findsNothing);
        if (viaLanguages) {
          await tester.pageBack();
          await tester.pumpAndSettle();
        }
        expect(changed, [key]);
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'sidebar search fits above the keyboard and back closes only the sidebar',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => showSideBar(
                  context,
                  const ReaderSettings(
                    showSearch: true,
                    comicId: 'comic',
                    comicSource: 'source',
                  ),
                  addBottomPadding: false,
                ),
                child: const Text('Open settings'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(ReaderSettings)).bottom, 844);
      tester.view.viewInsets = const FakeViewPadding(bottom: 300);
      tester.view.padding = const FakeViewPadding(top: 24);
      await search(tester, 'Split wide pages');
      expect(tester.getRect(find.byType(ReaderSettings)).bottom, 544);
      final result = find.byKey(
        const ValueKey('settings-result-Split wide pages'),
      );
      expect(result.hitTestable(), findsOneWidget);
      expect(tester.getRect(result).bottom, lessThan(844 - 300));
      expect(
        tester.getRect(find.byType(TextField)).top,
        greaterThanOrEqualTo(24),
      );
      await select(tester, 'Split wide pages');
      expect(find.text('Split wide pages').hitTestable(), findsOneWidget);
      await tester.tap(find.byTooltip('Back'));
      await tester.pumpAndSettle();
      expect(find.byType(ReaderSettings), findsNothing);
      expect(find.text('Open settings'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'a 400 pixel sidebar keeps child pages local on a 2560 pixel desktop',
    (tester) async {
      tester.view.physicalSize = const Size(2560, 1440);
      tester.view.devicePixelRatio = 1;
      tester.view.padding = const FakeViewPadding(bottom: 32);
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.centerLeft,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Reader canvas'),
                  Builder(
                    builder: (context) => TextButton(
                      onPressed: () => showSideBar(
                        context,
                        const ReaderSettingsPanel(
                          child: ReaderSettings(
                            showSearch: true,
                            comicId: 'comic',
                            comicSource: 'source',
                          ),
                        ),
                        width: 400,
                        addBottomPadding: false,
                      ),
                      child: const Text('Open settings'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open settings'));
      await tester.pumpAndSettle();

      void expectLocalPage() {
        final bounds = tester.getRect(find.byType(ReaderSettings).last);
        expect(bounds.left, closeTo(2160, 0.01));
        expect(bounds.width, closeTo(400, 0.01));
        expect(bounds.bottom, 1440);
        expect(find.text('Reader canvas'), findsOneWidget);
        expect(
          tester.getRect(find.text('Reader canvas')).right,
          lessThan(2160),
        );
        expect(tester.takeException(), isNull);
      }

      Future<void> openPage(String title) async {
        final link = find.text(title);
        await tester.ensureVisible(link);
        await tester.pumpAndSettle();
        await tester.tap(link);
        await tester.pumpAndSettle();
        expectLocalPage();
      }

      expectLocalPage();
      await search(tester, 'Proxy');
      expect(find.text('No matching settings'), findsOneWidget);
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      expect(find.text('Enable comic specific settings'), findsOneWidget);
      expect(find.text('Enable device specific settings'), findsNothing);

      await openPage('Page layout');
      expect(
        tester.widget<ReaderSettings>(find.byType(ReaderSettings).last).section,
        'Page layout',
      );
      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expectLocalPage();
      expect(find.byType(TextField), findsOneWidget);

      await openPage('AI Translation');
      final translation = tester.widget<ReaderSettings>(
        find.byType(ReaderSettings).last,
      );
      expect(translation.translationOnly, isTrue);
      expect(translation.comicId, 'comic');
      expect(translation.comicSource, 'source');
      expect(find.text('LLM providers'), findsOneWidget);
      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expectLocalPage();
      expect(find.byType(TextField), findsOneWidget);

      await tester.tap(find.byTooltip('Back').last);
      await tester.pumpAndSettle();
      expect(find.byType(ReaderSettingsPanel), findsNothing);
      expect(find.byType(ReaderSettings), findsNothing);
      expect(find.text('Reader canvas').hitTestable(), findsOneWidget);
      expect(find.text('Open settings').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}
