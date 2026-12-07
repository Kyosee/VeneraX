import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/pages/comic_details_page/glossary_editor.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/data_sync.dart';

class _Sync extends ChangeNotifier implements DataSync {
  @override
  void onTranslationsChanged() {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final service = ImageTranslationService.instance;
  late Directory temp;
  late String oldDataPath;
  late String cover;
  late Map<String, dynamic> oldImplicitData;
  final oldSettings = <String, dynamic>{};
  const screenshotDir = String.fromEnvironment('GLOSSARY_SCREENSHOT_DIR');
  const previewFont = String.fromEnvironment('GLOSSARY_PREVIEW_FONT');

  setUpAll(() async {
    await AppTranslation.init();
    if (previewFont.isNotEmpty) {
      await (FontLoader('Roboto')..addFont(
            File(previewFont).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
      await (FontLoader(
        'MaterialIcons',
      )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
    }
    oldDataPath = App.dataPath;
    oldImplicitData = appdata.implicitData;
    for (final key in [
      'language',
      'imageTranslationSource',
      'imageTranslationTarget',
      'comicSpecificSettings',
      'deviceSpecificSettings',
    ]) {
      oldSettings[key] = appdata.settings[key];
    }
    temp = await Directory.systemTemp.createTemp('glossary-editor-');
    App.dataPath = temp.path;
    await TranslationStore().init();
    final recorder = ui.PictureRecorder();
    Canvas(recorder).drawColor(Colors.teal, BlendMode.src);
    final picture = recorder.endRecording();
    final image = await picture.toImage(42, 56);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final file = File('${temp.path}/cover.png');
    await file.writeAsBytes(png!.buffer.asUint8List());
    cover = 'file://${file.path}';
    image.dispose();
    picture.dispose();
  });

  setUp(() {
    DataSync.instance = _Sync();
    TranslationStore().clearAll();
    appdata.implicitData = {
      ComicGlossaries.termsKey: {
        'current@src': {'まひろ': '真寻'},
      },
    };
    appdata.settings['language'] = 'en-US';
    appdata.settings['imageTranslationSource'] = 'ja';
    appdata.settings['imageTranslationTarget'] = 'zh';
    appdata.settings['comicSpecificSettings'] = <String, dynamic>{};
    appdata.settings['deviceSpecificSettings'] = <String, dynamic>{};
    service.reloadSyncedPrefs();
  });

  tearDown(() {
    DataSync.instance = null;
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  });

  tearDownAll(() async {
    TranslationStore().close();
    appdata.implicitData = oldImplicitData;
    for (final entry in oldSettings.entries) {
      appdata.settings[entry.key] = entry.value;
    }
    service.reloadSyncedPrefs();
    App.dataPath = oldDataPath;
    await temp.delete(recursive: true);
  });

  void addComic(
    String id,
    String title, {
    String source = 'onimai',
    String? image,
  }) {
    (appdata.implicitData[ComicGlossaries.termsKey] as Map)['$id@$source'] = {
      'みはり': '美波里',
    };
    final chapter = TranslationChapterIdentity(
      scopePrefix: 'pageTranslation@2@ja>zh@$source@$id@ch1@',
      sourceKey: source,
      comicId: id,
      chapterId: 'ch1',
      sourceLang: 'ja',
      targetLang: 'zh',
      comicTitle: title,
      comicCover: image ?? cover,
    );
    TranslationStore().put(
      '${chapter.scopePrefix}page1',
      const [],
      chapter: chapter,
    );
    service.reloadSyncedPrefs();
  }

  Future<void> showEditor(
    WidgetTester tester, {
    double width = 600,
    double height = 844,
    double textScale = 1,
  }) async {
    tester.view.physicalSize = Size(width, height);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = textScale;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const ValueKey('glossary-preview'),
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          navigatorKey: App.rootNavigatorKey,
          home: const GlossaryEditorPage(
            cid: 'current',
            sourceKey: 'src',
            title: 'Current comic',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> showComicPicker(WidgetTester tester) async {
    await tester.tap(find.byTooltip('Import glossary'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('From another comic'));
    await tester.pumpAndSettle();
  }

  Future<void> apply(WidgetTester tester) async {
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Import'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Import'));
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
        if (find.widgetWithText(FilledButton, 'Import').evaluate().isEmpty) {
          break;
        }
      }
    });
    await tester.pumpAndSettle();
    expect(find.text('Import preview'), findsNothing);
    expect(tester.takeException(), isNull);
  }

  Map<String, String> largeGlossary(int count) => {
    for (var i = 0; i < count; i++) 'Name$i': '译名$i',
  };

  void setCurrentTerms(Map<String, String> terms) {
    (appdata.implicitData[ComicGlossaries.termsKey] as Map)['current@src'] =
        terms;
    service.reloadSyncedPrefs();
  }

  Future<void> settleCovers(WidgetTester tester) async {
    final elements = find.byType(Image).evaluate().toList();
    await tester.runAsync(() async {
      final done = Future.wait([
        for (final element in elements)
          () {
            final image = element.widget as Image;
            final stream = image.image.resolve(
              createLocalImageConfiguration(element),
            );
            final done = Completer<void>();
            late ImageStreamListener listener;
            void complete() {
              stream.removeListener(listener);
              if (!done.isCompleted) done.complete();
            }

            listener = ImageStreamListener(
              (_, _) => complete(),
              onError: (_, _) => complete(),
            );
            stream.addListener(listener);
            return done.future;
          }(),
      ]);
      var complete = false;
      unawaited(done.then((_) => complete = true));
      for (var frame = 0; frame < 100 && !complete; frame++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump(const Duration(milliseconds: 20));
      }
      expect(complete, isTrue, reason: 'Local covers did not finish loading');
    });
    await tester.pumpAndSettle();
  }

  Future<void> saveScreenshot(WidgetTester tester, String name) async {
    if (screenshotDir.isEmpty) return;
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(const ValueKey('glossary-preview')),
    );
    await tester.runAsync(() async {
      final image = await boundary.toImage();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      await Directory(screenshotDir).create(recursive: true);
      await File(
        '$screenshotDir/$name.png',
      ).writeAsBytes(png!.buffer.asUint8List());
      image.dispose();
    });
  }

  testWidgets('comic picker stays usable on short screens with large text', (
    tester,
  ) async {
    addComic('available', 'Available cover');
    await showEditor(tester, width: 320, height: 480, textScale: 2);
    await showComicPicker(tester);
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('Available cover'),
      200,
      scrollable: find
          .byWidgetPredicate(
            (widget) =>
                widget is Scrollable &&
                widget.axisDirection == AxisDirection.down,
          )
          .last,
    );
    await settleCovers(tester);
    await saveScreenshot(tester, 'issue-405-glossary-short-large-text');
    await tester.tap(find.text('Available cover'));
    await tester.pumpAndSettle();
    expect(find.text('Import preview'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'comic picker loads covers and retains failed-cover placeholders',
    (tester) async {
      addComic('available', 'Available cover');
      addComic(
        'missing',
        'Missing cover',
        image: 'file://${temp.path}/missing.png',
      );
      await showEditor(tester);
      await showComicPicker(tester);
      await settleCovers(tester);

      final available = find.widgetWithText(ListTile, 'Available cover');
      final missing = find.widgetWithText(ListTile, 'Missing cover');
      expect(available, findsOneWidget);
      expect(find.text('onimai · available'), findsOneWidget);
      expect(
        tester
            .widget<RawImage>(
              find.descendant(of: available, matching: find.byType(RawImage)),
            )
            .image,
        isNotNull,
      );
      expect(
        find.descendant(
          of: missing,
          matching: find.byIcon(Icons.book_outlined),
        ),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
      await saveScreenshot(tester, 'issue-405-glossary-wide');
    },
  );

  testWidgets('comic picker searches title, source and comic identifier', (
    tester,
  ) async {
    addComic('alpha-17', 'First title', source: 'niconico');
    addComic('beta-24', 'Second title');
    await showEditor(tester);
    await showComicPicker(tester);
    await settleCovers(tester);
    final search = find.descendant(
      of: find.byType(Dialog),
      matching: find.byType(TextField),
    );
    for (final query in ['FIRST TITLE', 'NICONICO', 'alpha-17']) {
      await tester.enterText(search, query);
      await tester.pumpAndSettle();
      expect(find.text('First title'), findsOneWidget);
      expect(find.text('Second title'), findsNothing);
    }
    await tester.enterText(search, 'beta-24');
    await tester.pumpAndSettle();
    expect(find.text('Second title'), findsOneWidget);
    expect(find.text('First title'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('large glossary searches the last saved source and translation', (
    tester,
  ) async {
    setCurrentTerms(largeGlossary(10000));
    await showEditor(tester, width: 360);
    expect(service.glossaryOf('current', 'src'), hasLength(10000));
    expect(find.text('10000 / 10000 terms'), findsOneWidget);
    expect(find.text('Name9999'), findsNothing);

    for (final query in [' NAME9999 ', '译名9999']) {
      await tester.enterText(find.byType(TextField), query);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(ListTile, 'Name9999'), findsOneWidget);
      expect(find.widgetWithText(ListTile, '译名9999'), findsOneWidget);
      expect(find.text('Name0'), findsNothing);
    }
    await saveScreenshot(tester, 'issue-405-glossary-large-search');
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('Name0'), findsOneWidget);
    expect(find.text('Name9999'), findsNothing);
    expect(service.glossaryOf('current', 'src'), hasLength(10000));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'comic picker keeps its search after scrolling and resets on reopen',
    (tester) async {
      addComic('excluded', 'Excluded comic');
      for (var i = 0; i < 31; i++) {
        addComic('book$i', 'Match manga $i');
      }
      await showEditor(tester, width: 360);
      await showComicPicker(tester);
      final search = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(TextField),
      );
      final list = find.descendant(
        of: find.byType(Dialog),
        matching: find.byType(ListView),
      );
      await tester.enterText(search, 'Match');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      await settleCovers(tester);
      expect(find.text('Excluded comic'), findsNothing);

      await tester.drag(list, const Offset(0, -1600));
      await tester.pumpAndSettle();
      await settleCovers(tester);
      expect(search, findsNothing);
      await tester.scrollUntilVisible(
        search,
        -400,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
        maxScrolls: 30,
      );
      await tester.pumpAndSettle();
      expect(tester.widget<TextField>(search).controller!.text, 'Match');
      expect(find.text('Excluded comic'), findsNothing);

      final cancel = find.widgetWithText(TextButton, 'Cancel');
      await tester.ensureVisible(cancel);
      await tester.pumpAndSettle();
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      await showComicPicker(tester);
      await settleCovers(tester);
      expect(tester.widget<TextField>(search).controller!.text, isEmpty);
      expect(find.text('Excluded comic'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('large glossary builds only nearby rows as the editor scrolls', (
    tester,
  ) async {
    setCurrentTerms(largeGlossary(10000));
    await showEditor(tester, width: 320);
    expect(find.text('Name0'), findsOneWidget);
    expect(find.text('Name80'), findsNothing);
    expect(find.byType(ListTile).evaluate().length, lessThan(100));

    await tester.scrollUntilVisible(
      find.text('Name80'),
      400,
      scrollable: find.descendant(
        of: find.byType(ListView),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Scrollable &&
              widget.axisDirection == AxisDirection.down,
        ),
      ),
      maxScrolls: 30,
    );
    await tester.pumpAndSettle();
    expect(find.text('Name80'), findsOneWidget);
    expect(find.text('Name0'), findsNothing);
    expect(find.byType(ListTile).evaluate().length, lessThan(100));
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'search survives header recycling and clearing restores all terms',
    (tester) async {
      setCurrentTerms(largeGlossary(10000));
      await showEditor(tester, width: 360);
      await tester.enterText(find.byType(TextField), 'Name1');
      FocusManager.instance.primaryFocus?.unfocus();
      await tester.pumpAndSettle();
      expect(find.text('Name0'), findsNothing);

      await tester.drag(find.byType(ListView), const Offset(0, -1800));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
      await tester.scrollUntilVisible(
        find.byType(TextField),
        -400,
        scrollable: find.descendant(
          of: find.byType(ListView),
          matching: find.byType(Scrollable),
        ),
        maxScrolls: 30,
      );
      await tester.pumpAndSettle();
      expect(
        tester.widget<TextField>(find.byType(TextField)).controller!.text,
        'Name1',
      );
      expect(find.text('Name0'), findsNothing);
      await tester.enterText(find.byType(TextField), '');
      await tester.pumpAndSettle();
      expect(find.text('Name0'), findsOneWidget);
      expect(find.text('译名0'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('narrow comic picker constrains long titles and source labels', (
    tester,
  ) async {
    final title = List.filled(12, 'A long manga title').join(' ');
    final source = List.filled(8, 'long-source').join('-');
    addComic('long-identifier', title, source: source);
    await showEditor(tester, width: 320);
    await showComicPicker(tester);
    await settleCovers(tester);
    final tile = tester.widget<ListTile>(find.widgetWithText(ListTile, title));
    expect((tile.title as Text).maxLines, 2);
    expect((tile.title as Text).overflow, TextOverflow.ellipsis);
    final sourceLabel = (tile.subtitle as Column).children.first as Text;
    expect(sourceLabel.maxLines, 1);
    expect(sourceLabel.overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await saveScreenshot(tester, 'issue-405-glossary-narrow');
  });

  testWidgets('paused sharing blocks editing but keeps export and detach', (
    tester,
  ) async {
    appdata.implicitData[ComicGlossaries.groupsKey] = {
      'shared': {
        'terms': {'まひろ': '真寻'},
        'blocked': ['みはり'],
        'members': ['current@src', 'linked@src'],
        'sourceLang': 'ko',
        'targetLang': 'zh',
      },
    };
    service.reloadSyncedPrefs();
    await showEditor(tester);
    expect(find.textContaining('shared glossary is paused'), findsOneWidget);
    for (final icon in [Icons.add, Icons.edit_outlined, Icons.delete_outline]) {
      expect(
        tester
            .widget<IconButton>(find.widgetWithIcon(IconButton, icon))
            .onPressed,
        isNull,
      );
    }
    expect(
      tester
          .widget<TextButton>(find.widgetWithText(TextButton, 'Unblock'))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.input_rounded),
          )
          .onPressed,
      isNotNull,
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    for (final label in ['Export glossary', 'Detach shared glossary']) {
      expect(
        tester
            .widget<PopupMenuItem<String>>(
              find.widgetWithText(PopupMenuItem<String>, label),
            )
            .enabled,
        isTrue,
      );
    }
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.widgetWithText(PopupMenuItem<String>, 'Clear glossary'),
          )
          .enabled,
      isFalse,
    );
    expect(service.glossaryOf('current', 'src'), {'まひろ': '真寻'});
    expect(tester.takeException(), isNull);
  });

  testWidgets('auto language locks disable incompatible glossary sharing', (
    tester,
  ) async {
    addComic('other', 'Other comic');
    appdata.settings['imageTranslationSource'] = 'auto';
    appdata.implicitData['imageTranslationComicLangs'] = {
      'current@src': 'ja',
      'other@onimai': 'ko',
    };
    service.reloadSyncedPrefs();
    await showEditor(tester);
    await showComicPicker(tester);
    await settleCovers(tester);
    await tester.tap(find.text('Other comic'));
    await tester.pumpAndSettle();
    expect(find.textContaining('translation languages differ'), findsOneWidget);
    final field = find.widgetWithText(
      DropdownButtonFormField<bool>,
      'Glossary maintenance',
    );
    final dropdown = tester.widget<DropdownButton<bool>>(
      find.descendant(of: field, matching: find.byType(DropdownButton<bool>)),
    );
    expect(
      dropdown.items!.singleWhere((item) => item.value == true).enabled,
      isFalse,
    );
    expect(
      dropdown.items!.singleWhere((item) => item.value == false).enabled,
      isTrue,
    );
    expect(tester.takeException(), isNull);
  });

  Future<void> preview(WidgetTester tester) async {
    addComic('other', 'Other comic');
    (appdata.implicitData[ComicGlossaries.termsKey] as Map)['other@onimai'] = {
      'まひろ': '真弘',
      'みはり': '美波里',
    };
    service.reloadSyncedPrefs();
    await showEditor(tester, width: 360);
    await showComicPicker(tester);
    await settleCovers(tester);
    await tester.tap(find.text('Other comic'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'import preview scrolls through final terms beyond the first 80',
    (tester) async {
      addComic('large', 'Large source comic');
      (appdata.implicitData[ComicGlossaries.termsKey] as Map)['large@onimai'] =
          largeGlossary(120);
      service.reloadSyncedPrefs();
      await showEditor(tester, width: 360);
      await showComicPicker(tester);
      await settleCovers(tester);
      await tester.tap(find.text('Large source comic'));
      await tester.pumpAndSettle();
      expect(
        find.text('120 new · 0 conflicts · 0 removed · 121 total'),
        findsOneWidget,
      );

      final terms = find.widgetWithText(ExpansionTile, 'Terms after import');
      await tester.ensureVisible(terms);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Terms after import'));
      await tester.pumpAndSettle();
      final list = find.descendant(of: terms, matching: find.byType(ListView));
      await tester.ensureVisible(list);
      await tester.pumpAndSettle();
      expect(find.text('Name119'), findsNothing);
      await tester.scrollUntilVisible(
        find.text('Name119'),
        200,
        scrollable: find.descendant(
          of: list,
          matching: find.byType(Scrollable),
        ),
        maxScrolls: 50,
      );
      await tester.pumpAndSettle();
      expect(find.text('Name119'), findsOneWidget);
      expect(find.text('译名119'), findsOneWidget);
      await saveScreenshot(tester, 'issue-405-glossary-large-preview');
      expect(service.glossaryOf('current', 'src'), {'まひろ': '真寻'});
      await apply(tester);
      expect(service.glossaryOf('current', 'src'), hasLength(121));
      expect(service.glossaryOf('current', 'src')['Name119'], '译名119');
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'saved glossaries remain selectable with clear translation status',
    (tester) async {
      addComic('on', 'Enabled comic');
      addComic('off', 'Disabled comic');
      appdata.implicitData['imageTranslationEnabledComics'] = {
        'on@onimai': true,
      };
      await showEditor(tester);
      await showComicPicker(tester);
      await settleCovers(tester);
      expect(find.text('AI translation on'), findsOneWidget);
      expect(find.text('AI translation off · glossary kept'), findsOneWidget);
      expect(
        find.textContaining('every comic with saved terms'),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.library_books_outlined), findsOneWidget);
    },
  );

  testWidgets('import tips explain merge replace and shared maintenance', (
    tester,
  ) async {
    await preview(tester);
    await tester.tap(find.text('How to import'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Merge keeps existing terms'), findsOneWidget);
    expect(find.textContaining('For the same original term'), findsOneWidget);
    expect(
      find.textContaining('Independent copy changes only this comic'),
      findsOneWidget,
    );
    await saveScreenshot(tester, 'issue-405-glossary-tips');
    expect(tester.takeException(), isNull);
  });

  testWidgets('many shared members scroll without overflowing the editor', (
    tester,
  ) async {
    appdata.implicitData[ComicGlossaries.groupsKey] = {
      'group': {
        'terms': {'まひろ': '真寻'},
        'blocked': <String>[],
        'members': ['current@src', for (var i = 0; i < 30; i++) 'member$i@src'],
        'sourceLang': 'ja',
        'targetLang': 'zh',
      },
    };
    service.reloadSyncedPrefs();
    await showEditor(tester, width: 320);
    await tester.tap(find.text('Shared by 31 comics'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.scrollUntilVisible(
      find.text('member29@src'),
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('member29@src'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  Future<void> choose(WidgetTester tester, String label, String value) async {
    final field = find.widgetWithText(DropdownButtonFormField<bool>, label);
    await tester.ensureVisible(field);
    await tester.tap(field);
    await tester.pumpAndSettle();
    await tester.tap(find.text(value).last);
    await tester.pumpAndSettle();
  }

  testWidgets('cancelled import leaves both original glossaries untouched', (
    tester,
  ) async {
    await preview(tester);
    expect(
      find.text('1 new · 1 conflicts · 0 removed · 2 total'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(service.glossaryOf('current', 'src'), {'まひろ': '真寻'});
    expect(service.glossaryOf('other', 'onimai')['まひろ'], '真弘');
    expect(service.glossaryMembers('current', 'src'), {'current@src'});
  });

  for (final preferImported in [false, true]) {
    testWidgets('independent merge respects conflict choice $preferImported', (
      tester,
    ) async {
      await preview(tester);
      if (preferImported) {
        await choose(
          tester,
          'Conflicting translations',
          'Use imported translations',
        );
      }
      await saveScreenshot(tester, 'issue-405-glossary-import');
      await apply(tester);
      expect(service.glossaryOf('current', 'src'), {
        'まひろ': preferImported ? '真弘' : '真寻',
        'みはり': '美波里',
      });
      await tester.runAsync(
        () => service.setGlossaryEntry('current', 'src', 'かえで', '枫'),
      );
      await tester.pumpAndSettle();
      expect(service.glossaryOf('other', 'onimai').containsKey('かえで'), isFalse);
      expect(service.glossaryMembers('current', 'src'), {'current@src'});
    });
  }

  testWidgets('shared replacement and detach keep a separate copy', (
    tester,
  ) async {
    (appdata.implicitData[ComicGlossaries.termsKey] as Map)['current@src'] = {
      'まひろ': '真寻',
      'かえで': '枫',
    };
    await preview(tester);
    await choose(tester, 'Import method', 'Replace terms');
    await choose(tester, 'Glossary maintenance', 'Share one glossary');
    expect(
      find.text('1 new · 1 conflicts · 1 removed · 2 total'),
      findsOneWidget,
    );
    await apply(tester);
    expect(service.glossaryMembers('current', 'src'), {
      'current@src',
      'other@onimai',
    });
    expect(service.glossaryOf('current', 'src'), {'まひろ': '真弘', 'みはり': '美波里'});
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Detach shared glossary'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.widgetWithText(FilledButton, 'Confirm'));
      for (var i = 0; i < 100; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
        await tester.pump();
        if (service.glossaryMembers('current', 'src').length == 1) break;
      }
    });
    await tester.pumpAndSettle();
    expect(service.glossaryMembers('current', 'src'), {'current@src'});
    expect(
      service.glossaryOf('current', 'src'),
      service.glossaryOf('other', 'onimai'),
    );
    await tester.runAsync(
      () => service.setGlossaryEntry('current', 'src', 'かえで', '枫'),
    );
    await tester.pumpAndSettle();
    expect(service.glossaryOf('other', 'onimai').containsKey('かえで'), isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'external TXT picker previews invalid terms and imports valid names',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final file = File('${temp.path}/names.TXT');
      await tester.runAsync(() => file.writeAsString('みはり=美波里\n123=数字\n'));
      const channel = MethodChannel('plugins.flutter.io/file_selector');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'openFile');
        expect(
          call.arguments['acceptedTypeGroups'][0]['extensions'],
          contains('txt'),
        );
        return [file.path];
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await showEditor(tester);
      await tester.tap(find.byTooltip('Import glossary'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await tester.tap(find.text('From a file'));
        for (var i = 0; i < 100; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
          await tester.pump();
          if (find.text('Import preview').evaluate().isNotEmpty) break;
        }
      });
      await tester.pumpAndSettle();
      expect(find.text('names.TXT'), findsOneWidget);
      expect(find.text('1 invalid terms will be skipped'), findsOneWidget);
      expect(service.glossaryOf('current', 'src'), {'まひろ': '真寻'});
      await apply(tester);
      expect(service.glossaryOf('current', 'src'), {'まひろ': '真寻', 'みはり': '美波里'});
      debugDefaultTargetPlatformOverride = null;
    },
  );
}
