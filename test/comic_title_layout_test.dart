import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/utils/translations.dart';

const _screenshots = String.fromEnvironment('COMIC_TITLE_SCREENSHOTS');
const _longTitle = 'A long comic title that wraps across more than one line';
final _titles = [
  _longTitle,
  'Short',
  '因为转生成为了命中注定要死的恶役小姐的哥哥，所以想要通过亲手抚养妹妹以改变未来',
  '異世界の図書館で新しい物語を見つけるために冒険を続けています',
  'UnbrokenVeryLongComicTitleWithoutAnySpaces0123456789',
  'First line\nSecond line\nThird line',
  'Fate/Grand Order -Epic of Remnant- 亞種特異點EX 深海電腦樂土 SE.RA.PH',
  '🚀📚 冒険の物語 — café e\u0301 世界',
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late String originalDataPath;
  final captureKey = GlobalKey();

  setUpAll(() async {
    await AppTranslation.init();
    directory = Directory.systemTemp.createTempSync('venera-comic-title-');
    originalDataPath = App.dataPath;
    App.dataPath = directory.path;
    await appdata.init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    await ReadLaterManager().init();
    if (_screenshots.isNotEmpty) {
      final font = FontLoader('Preview');
      font.addFont(
        File(
          'C:/Windows/Fonts/msyh.ttc',
        ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
      await font.load();
      final emoji = FontLoader('PreviewEmoji');
      emoji.addFont(
        File(
          'C:/Windows/Fonts/seguiemj.ttf',
        ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
      );
      await emoji.load();
      final icons = FontLoader('MaterialIcons');
      icons.addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
      await icons.load();
    }
  });

  tearDownAll(() async {
    await appdata.saveData(false);
    ReadLaterManager().close();
    LocalFavoritesManager().close();
    HistoryManager().close();
    App.dataPath = originalDataPath;
    directory.deleteSync(recursive: true);
  });

  setUp(() {
    appdata.settings['language'] = 'en-US';
    appdata.settings['blockedWords'] = <String>[];
    appdata.settings['showPageCountOnTile'] = true;
    appdata.settings['showFavoriteStatusOnTile'] = false;
    appdata.settings['showReadLaterStatusOnTile'] = false;
    appdata.settings['showHistoryStatusOnTile'] = false;
  });

  Future<void> pumpGrid(
    WidgetTester tester, {
    required String mode,
    required double width,
    double tileScale = 1,
    double textScale = 1,
    bool selection = false,
    TargetPlatform platform = TargetPlatform.android,
  }) async {
    final previousPlatform = debugDefaultTargetPlatformOverride;
    debugDefaultTargetPlatformOverride = platform;
    tester.view.physicalSize = Size(width, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    appdata.settings['comicDisplayMode'] = mode;
    appdata.settings['comicTileScale'] = tileScale;
    final comics = [
      for (var i = 0; i < _titles.length; i++)
        Comic(
          _titles[i],
          '',
          '$i',
          'An author with a long name',
          ['language:chinese', 'genre:adventure'],
          'A long description',
          'title-layout-test',
          120,
          null,
        ),
    ];
    await tester.pumpWidget(
      RepaintBoundary(
        key: captureKey,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            fontFamily: _screenshots.isEmpty ? null : 'Preview',
            fontFamilyFallback: _screenshots.isEmpty ? null : ['PreviewEmoji'],
          ),
          home: MediaQuery(
            data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
            child: Scaffold(
              body: CustomScrollView(
                slivers: [
                  SliverGridComics(
                    comics: comics,
                    enableHero: false,
                    selections: selection
                        ? {for (final c in comics) c: true}
                        : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    debugDefaultTargetPlatformOverride = previousPlatform;
  }

  Future<void> capture(WidgetTester tester, String name) async {
    if (_screenshots.isEmpty) return;
    await tester.runAsync(() async {
      final boundary =
          captureKey.currentContext!.findRenderObject()
              as RenderRepaintBoundary;
      final image = await boundary.toImage();
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final file = File('$_screenshots/$name.png');
      await file.parent.create(recursive: true);
      await file.writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });
  }

  void expectTextInsideTiles(WidgetTester tester) {
    for (final tile in find.byType(ComicTile).evaluate()) {
      final tileBox = tile.renderObject! as RenderBox;
      final bounds = tileBox.localToGlobal(Offset.zero) & tileBox.size;
      for (final text
          in find
              .descendant(
                of: find.byWidget(tile.widget),
                matching: find.byType(RichText),
              )
              .evaluate()) {
        final box = text.renderObject! as RenderBox;
        final rect = Rect.fromPoints(
          box.localToGlobal(Offset.zero),
          box.localToGlobal(Offset(box.size.width, box.size.height)),
        );
        expect(rect.left, greaterThanOrEqualTo(bounds.left - 0.01));
        expect(rect.right, lessThanOrEqualTo(bounds.right + 0.01));
        expect(rect.top, greaterThanOrEqualTo(bounds.top - 0.01));
        expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + 0.01));
      }
    }
  }

  for (final mode in ['detailed', 'brief']) {
    testWidgets('$mode wraps long titles and aligns neighboring tiles', (
      tester,
    ) async {
      await pumpGrid(tester, mode: mode, width: 800);
      await capture(tester, '$mode-default');
      expect(tester.takeException(), isNull);
      final title = tester.renderObject<RenderParagraph>(find.text(_longTitle));
      final boxes = title.getBoxesForSelection(
        const TextSelection(baseOffset: 0, extentOffset: _longTitle.length),
      );
      expect(boxes.map((box) => box.top).toSet().length, 2);
      if (mode == 'brief') {
        expect(title.getTransformTo(null).entry(0, 0), closeTo(1, 0.01));
        expect(
          tester.getTopLeft(find.text(_longTitle)).dy,
          tester.getTopLeft(find.text('Short')).dy,
        );
      }
      expectTextInsideTiles(tester);
    });

    testWidgets('$mode preserves title glyph height on other platforms', (
      tester,
    ) async {
      for (final platform in [
        TargetPlatform.iOS,
        TargetPlatform.macOS,
        TargetPlatform.linux,
      ]) {
        await pumpGrid(
          tester,
          mode: mode,
          width: 800,
          textScale: 2.5,
          platform: platform,
        );
        expect(tester.takeException(), isNull);
        for (final title in _titles) {
          final finder = find.text(title.replaceAll('\n', ''));
          if (finder.evaluate().isEmpty) continue;
          final paragraph = tester.renderObject<RenderParagraph>(finder);
          expect(
            paragraph.getMaxIntrinsicHeight(paragraph.size.width),
            lessThanOrEqualTo(paragraph.size.height + 0.01),
            reason: '$mode / ${platform.name} / $title',
          );
        }
      }
    });

    for (final platform in [TargetPlatform.android, TargetPlatform.windows]) {
      testWidgets(
        '$mode fits compact and enlarged layouts on ${platform.name}',
        (tester) async {
          for (final width in [320.0, 359.0, 360.0, 719.0, 720.0]) {
            for (final tileScale in [0.75, 1.0, 1.25]) {
              for (final textScale in [1.0, 2.5]) {
                await pumpGrid(
                  tester,
                  mode: mode,
                  width: width,
                  tileScale: tileScale,
                  textScale: textScale,
                  selection: true,
                  platform: platform,
                );
                expect(
                  tester.takeException(),
                  isNull,
                  reason: '$width / $tileScale / $textScale',
                );
                expectTextInsideTiles(tester);
              }
            }
          }
          await capture(tester, '$mode-${platform.name}-large-text');
        },
      );
    }
  }

  testWidgets('brief covers keep their height when text grows', (tester) async {
    await pumpGrid(tester, mode: 'brief', width: 800);
    final firstTitle = find.text(_longTitle);
    final originalTitleTop = tester.getTopLeft(firstTitle).dy;
    await pumpGrid(tester, mode: 'brief', width: 800, textScale: 2.5);
    expect(tester.getTopLeft(firstTitle).dy, closeTo(originalTitleTop, 0.01));
    expect(tester.takeException(), isNull);
  });

  testWidgets('wrapped mobile title keeps its action menu usable', (
    tester,
  ) async {
    await pumpGrid(tester, mode: 'detailed', width: 320, textScale: 2.5);
    final menu = find.byTooltip('Actions').first;
    expect(tester.getSize(menu).width, greaterThanOrEqualTo(48));
    expect(tester.getSize(menu).height, greaterThanOrEqualTo(48));
    await tester.tap(menu);
    await tester.pumpAndSettle();
    expect(find.text('Copy Title'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
