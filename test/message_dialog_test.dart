import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/utils/translations.dart';

Future<BuildContext> mountPage(
  WidgetTester tester, {
  Brightness brightness = Brightness.light,
  double textScale = 1,
  Widget? body,
}) async {
  late BuildContext page;
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: brightness),
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: OverlayWidget(child!),
      ),
      home: Builder(
        builder: (context) {
          page = context;
          return Scaffold(body: body);
        },
      ),
    ),
  );
  return page;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await AppTranslation.init();
    appdata.settings['language'] = 'en-US';
  });

  for (final brightness in Brightness.values) {
    testWidgets('dialog and toast have no outer ring in $brightness', (
      tester,
    ) async {
      final page = await mountPage(tester, brightness: brightness);
      showInfoDialog(context: page, title: 'Message', content: 'Details');
      await tester.pumpAndSettle();
      final dialog = tester.widget<Dialog>(find.byType(Dialog));
      expect(dialog.elevation, 0);
      expect((dialog.shape! as RoundedRectangleBorder).side, BorderSide.none);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      showToast(context: page, message: 'Path copied');
      await tester.pump();
      final toast = tester.widget<Material>(
        find
            .ancestor(
              of: find.text('Path copied'),
              matching: find.byType(Material),
            )
            .first,
      );
      expect(toast.elevation, 0);
      await tester.pump(const Duration(seconds: 10));
    });

    testWidgets('confirm wraps actions and cancels safely in $brightness', (
      tester,
    ) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(320, 640);
      addTearDown(tester.view.reset);
      final page = await mountPage(
        tester,
        brightness: brightness,
        textScale: 1.8,
      );
      var confirmations = 0;
      void open() => showConfirmDialog(
        context: page,
        title: 'Merge local comics?',
        content: 'The selected directory already contains files.',
        confirmText: 'Continue merging',
        onConfirm: () => confirmations++,
      );
      open();
      await tester.pumpAndSettle();
      expect(find.byType(OutlinedButton), findsOneWidget);
      final cancel = find.text('Cancel');
      final confirm = find.text('Continue merging');
      expect(
        tester.getTopLeft(confirm).dy,
        greaterThan(tester.getTopLeft(cancel).dy),
      );
      await tester.tap(cancel);
      await tester.pumpAndSettle();
      expect(confirmations, 0);
      open();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byType(ContentDialog), findsNothing);
      expect(confirmations, 0);
      open();
      await tester.pumpAndSettle();
      await tester.ensureVisible(confirm);
      await tester.tap(confirm);
      await tester.pumpAndSettle();
      expect(confirmations, 1);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets(
    'progress keeps early updates and distinguishes background from cancel',
    (tester) async {
      final page = await mountPage(tester);
      var canceled = 0;
      var backgrounded = 0;
      LoadingDialogController open() => showLoadingDialog(
        page,
        barrierDismissible: false,
        withProgress: true,
        secondaryButtonText: 'Background',
        onSecondary: () => backgrounded++,
        onCancel: () => canceled++,
      );
      final controller = open();
      controller.setMessage('Preparing backup');
      controller.setProgress(.35);
      await tester.pumpAndSettle();
      expect(find.text('Preparing backup'), findsOneWidget);
      expect(find.text('35%'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(controller.closed, isFalse);
      expect(find.byTooltip('Close'), findsNothing);
      await tester.tap(find.widgetWithText(FilledButton, 'Background'));
      await tester.pumpAndSettle();
      expect(controller.closed, isTrue);
      expect(backgrounded, 1);
      expect(canceled, 0);
      open();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(canceled, 1);
      expect(backgrounded, 1);
    },
  );

  testWidgets('reading an error is not styled as a destructive action', (
    tester,
  ) async {
    final page = await mountPage(tester, brightness: Brightness.dark);
    showInfoDialog(
      context: page,
      title: 'Export failed',
      content: 'No space',
      tone: DialogTone.error,
      detail: const DialogDetails(
        entries: {'Backup file': 'my-library.venera'},
      ),
    );
    await tester.pumpAndSettle();
    Color? actionColor() => tester
        .widget<Material>(
          find.descendant(
            of: find.byType(FilledButton),
            matching: find.byType(Material),
          ),
        )
        .color;
    expect(actionColor(), const Color(0xffa9bcff));
    expect(
      tester.widget<Icon>(find.byIcon(Icons.error_outline_rounded)).color,
      const Color(0xffffadb6),
    );
    expect(find.text('my-library.venera'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    showConfirmDialog(
      context: page,
      title: 'Delete?',
      content: 'Delete the item?',
      destructive: true,
      onConfirm: () {},
    );
    await tester.pumpAndSettle();
    expect(actionColor(), const Color(0xffffadb6));
  });

  testWidgets('finishing an input dialog leaves a newer notice open', (
    tester,
  ) async {
    final page = await mountPage(tester);
    final validation = Completer<String?>();
    showInputDialog(
      context: page,
      title: 'Edit name',
      onConfirm: (_) => validation.future,
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Confirm'));
    await tester.pump();
    showInfoDialog(context: page, title: 'New notice', content: 'Details');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));

    validation.complete(null);
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('New notice').hitTestable(), findsOneWidget);
    expect(find.text('Edit name'), findsNothing);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();
    expect(Navigator.of(page).canPop(), isFalse);
  });

  testWidgets('a plain toast lets taps reach the page beneath it', (
    tester,
  ) async {
    var taps = 0;
    final page = await mountPage(
      tester,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => taps++,
        child: const SizedBox.expand(),
      ),
    );
    showToast(context: page, message: 'Download started');
    await tester.pump();
    await tester.tapAt(tester.getCenter(find.text('Download started')));
    expect(taps, 1);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('an undo toast replaces old feedback and runs its action once', (
    tester,
  ) async {
    final page = await mountPage(tester);
    showToast(context: page, message: 'Path copied');
    await tester.pump();
    var restored = 0;
    showToast(
      context: page,
      message: 'History removed',
      actionLabel: 'Undo',
      onAction: () => restored++,
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 5));
    expect(find.text('Path copied'), findsNothing);
    final undo = find.widgetWithText(TextButton, 'Undo');
    final press = tester.widget<TextButton>(undo).onPressed!;
    await tester.tap(undo);
    press();
    await tester.pump();
    expect(find.text('Undo'), findsNothing);
    expect(restored, 1);
  });
}
