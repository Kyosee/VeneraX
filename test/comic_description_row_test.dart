import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/utils/translations.dart';

// The detail page renders the full description below its header, so the
// header's one-line description row would only repeat it there.

Widget _host({required bool showDescription}) {
  return MaterialApp(
    home: Scaffold(
      body: SingleChildScrollView(
        child: ComicDescription(
          title: 'Comic',
          subtitle: 'Artist',
          description: 'A long synopsis',
          enableTranslate: false,
          pagesText: '30',
          showTitle: false,
          showDescription: showDescription,
        ),
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(AppTranslation.init);

  testWidgets('a long title wraps while keeping metadata below it', (
    tester,
  ) async {
    const title = 'A long comic title that needs another line';
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 240,
            height: 140,
            child: ComicDescription(
              title: title,
              subtitle: 'Artist',
              description: 'Synopsis',
              badge: 'Source',
              enableTranslate: false,
              pagesText: '30',
              rating: 4,
            ),
          ),
        ),
      ),
    );
    final paragraph = tester.renderObject<RenderParagraph>(find.text(title));
    final boxes = paragraph.getBoxesForSelection(
      const TextSelection(baseOffset: 0, extentOffset: title.length),
    );
    expect(boxes.map((box) => box.top).toSet().length, 2);
    expect(
      tester.getTopLeft(find.text('Artist')).dy,
      greaterThan(tester.getBottomLeft(find.text(title)).dy),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('large text and a menu stay inside a compact tile', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2.5)),
          child: Scaffold(
            body: SizedBox(
              width: 180,
              height: 98,
              child: ComicDescription(
                title: 'A very long comic title that needs multiple lines',
                subtitle: 'Artist',
                description: 'Synopsis',
                enableTranslate: false,
                rating: 4,
                badge: 'Source',
                pagesText: '30',
                tags: const ['language:chinese', 'adventure'],
                titleTrailing: IconButton(
                  onPressed: () {},
                  icon: const Icon(Icons.more_horiz),
                  constraints: const BoxConstraints(
                    minWidth: 48,
                    minHeight: 48,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    final bounds = tester.getRect(find.byType(ComicDescription));
    for (final element in find.byType(RichText).evaluate()) {
      final box = element.renderObject! as RenderBox;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(rect.bottom, lessThanOrEqualTo(bounds.bottom + 0.01));
      expect(rect.right, lessThanOrEqualTo(bounds.right + 0.01));
    }
  });

  testWidgets(
    'a menu button costs a tile no metadata rows',
    (tester) async {
      const values = ['Artist', '30', '2023-10-25', 'Site', 'romance / school'];
      var menuPresses = 0;
      Future<void> pumpTile({required bool menu}) {
        return tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Align(
                alignment: Alignment.topLeft,
                child: SizedBox(
                  width: 280,
                  height: 132,
                  child: ComicDescription(
                    title: 'Comic',
                    subtitle: 'Artist',
                    description: '',
                    enableTranslate: false,
                    badge: 'Site',
                    pagesText: '30',
                    updateText: '2023-10-25',
                    tags: const ['romance', 'school'],
                    titleTrailing: menu
                        ? IconButton(
                            onPressed: () => menuPresses++,
                            icon: const Icon(Icons.more_horiz),
                            iconSize: 20,
                            constraints: const BoxConstraints(
                              minWidth: 48,
                              minHeight: 48,
                            ),
                          )
                        : null,
                  ),
                ),
              ),
            ),
          ),
        );
      }

      List<Rect> shownRows() => [
        for (final value in values)
          if (find.text(value).evaluate().isNotEmpty)
            tester.getRect(find.text(value)),
      ];

      await pumpTile(menu: false);
      expect(shownRows(), hasLength(values.length));

      await pumpTile(menu: true);
      expect(tester.takeException(), isNull);
      final rows = shownRows();
      expect(rows, hasLength(values.length));
      final title = tester.getRect(find.text('Comic'));
      expect(rows.first.top - title.bottom, lessThan(8));
      final icon = tester.getRect(find.byIcon(Icons.more_horiz));
      expect(icon.center.dy, closeTo(title.center.dy, 1));
      final button = tester.getRect(find.byType(IconButton));
      for (final row in rows) {
        expect(row.overlaps(button), isFalse);
      }

      // The icon is drawn higher, but the whole 48px slot still takes taps.
      final description = tester.getRect(find.byType(ComicDescription));
      await tester.tapAt(icon.center);
      await tester.tapAt(Offset(button.center.dx, description.top + 46));
      expect(menuPresses, 2);
    },
    variant: TargetPlatformVariant.mobile(),
  );

  testWidgets('a comic tile keeps its description row', (tester) async {
    await tester.pumpWidget(_host(showDescription: true));

    expect(find.text('Description'), findsOneWidget);
    expect(find.text('A long synopsis'), findsOneWidget);
  });

  testWidgets('the detail header drops the description row only', (
    tester,
  ) async {
    await tester.pumpWidget(_host(showDescription: false));

    expect(find.text('Description'), findsNothing);
    expect(find.text('A long synopsis'), findsNothing);
    expect(find.text('Pages'), findsOneWidget);
    expect(find.text('30'), findsOneWidget);
  });

  testWidgets('the scrolling detail header keeps wrapped tag actions', (
    tester,
  ) async {
    String? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: SizedBox(
              width: 240,
              child: ComicDescription(
                title: 'A long comic title in the detail header',
                subtitle: 'Artist',
                description: '',
                enableTranslate: false,
                showTitle: false,
                pagesText: '30',
                tags: const [
                  'genre:An adventure in another world',
                  'genre:Another long tag on its own line',
                  'genre:Last tag',
                ],
                onTapAuthor: (value, namespace) => selected = value,
                onTapTag: (value, namespace) => selected = value,
              ),
            ),
          ),
        ),
      ),
    );
    expect(find.text('Another long tag on its own line'), findsOneWidget);
    await tester.tap(find.text('Last tag'));
    expect(selected, 'Last tag');
    await tester.tap(find.text('Artist'));
    expect(selected, 'Artist');
    expect(tester.takeException(), isNull);
  });
}
