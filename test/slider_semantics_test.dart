import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/custom_slider.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/translations.dart';

// Windows cannot resolve a hit-test node missing from the traversal tree.
void expectConnectedSemantics(WidgetTester tester) {
  final owner = tester.binding.renderViews.single.owner!.semanticsOwner!;
  final root = owner.rootSemanticsNode!;
  final hitTest = <SemanticsNode>[];
  bool visit(SemanticsNode node) {
    hitTest.add(node);
    node.visitChildren(visit);
    return true;
  }

  root.visitChildren(visit);
  expect(hitTest, unorderedEquals(collectAllSemanticsNodesFrom(root)));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(AppTranslation.init);

  for (final (title, home) in const [
    ('OCR parallelism (0 = auto)', SettingsPage()),
    ('Night mode intensity', Scaffold(body: ReaderSettings(showSearch: true))),
  ]) {
    testWidgets(
      'slider stays connected while search reveals $title',
      (tester) async {
        appdata.settings['language'] = 'en-US';
        appdata.settings['readerNightMode'] = true;
        await tester.pumpWidget(MaterialApp(home: home));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField).first, title);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(ValueKey('settings-result-$title')));
        // Search hides the page for its first frame while locating the row.
        await tester.pump();
        expect(find.byType(Slider), findsWidgets);
        expectConnectedSemantics(tester);
        await tester.pumpAndSettle();
        expect(
          find.widgetWithText(ListTile, title).hitTestable(),
          findsOneWidget,
        );
        final row = find.semantics.byLabel(title).evaluate().single.parent!;
        final controls = collectAllSemanticsNodesFrom(row).where(
          (node) => node.getSemanticsData().hasAction(SemanticsAction.increase),
        );
        expect(controls, hasLength(1));
        expect(
          controls.single.getSemanticsData().hasAction(
            SemanticsAction.decrease,
          ),
          isTrue,
        );
        expectConnectedSemantics(tester);
        await tester.pumpWidget(const SizedBox());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.windows),
    );
  }

  testWidgets(
    'reader slider and its overlay enter and leave semantics together',
    (tester) async {
      final changes = <double>[];
      final focus = FocusNode();
      addTearDown(focus.dispose);
      final visible = ValueNotifier(false);
      addTearDown(visible.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: visible,
              builder: (_, show, child) => AnimatedOpacity(
                opacity: show ? 1 : 0,
                duration: const Duration(milliseconds: 160),
                child: child,
              ),
              child: CustomSlider(
                min: 1,
                max: 21,
                value: 11,
                divisions: 20,
                onChanged: changes.add,
                focusNode: focus,
              ),
            ),
          ),
        ),
      );

      final slider = find.semantics.byAction(SemanticsAction.increase);
      expectConnectedSemantics(tester);
      expect(slider, findsNothing);
      for (var i = 0; i < 2; i++) {
        visible.value = true;
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 16));
        expectConnectedSemantics(tester);
        await tester.pumpAndSettle();
        tester.semantics.increase(slider);
        tester.semantics.decrease(slider);
        focus.requestFocus();
        await tester.pump();
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        expect(changes, [12, 10, 12]);
        changes.clear();
        visible.value = false;
        await tester.pumpAndSettle();
        expectConnectedSemantics(tester);
        expect(slider, findsNothing);
      }
    },
    variant: TargetPlatformVariant.all(),
  );
}
