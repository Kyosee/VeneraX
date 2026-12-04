import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/tv/widgets/tv_sync_diagnostics_view.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() async {
    Log.isMuted = true;
    await AppTranslation.init();
  });
  tearDownAll(() => Log.isMuted = false);

  test(
    'diagnostics omit error contents and keep a bounded metadata report',
    () {
      final diagnostics = TvSyncDiagnostics.instance;
      final values = <String, num>{'count': 2};
      diagnostics.record('test.read', values);
      values['count'] = 99;
      diagnostics.failure(
        'test.read',
        StateError('private-password-and-title'),
      );
      if (!tvSyncDiagnosticsEnabled) {
        expect(diagnostics.events, isEmpty);
        return;
      }
      expect(diagnostics.events.first.values['count'], 2);
      expect(diagnostics.report, contains('failed.StateError'));
      expect(diagnostics.report, isNot(contains('private-password-and-title')));
      for (var i = 0; i < 105; i++) {
        diagnostics.record('test.read', {'count': i});
      }
      expect(diagnostics.events, hasLength(100));
      expect(diagnostics.events.last.values['count'], 104);
    },
  );

  testWidgets(
    'remote can focus Copy and copy the diagnostic report',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 720);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? copied;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            copied = call.arguments['text'] as String;
          }
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      TvSyncDiagnostics.instance.record('view.history', {
        'read': 2,
        'visible': 2,
      });
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Padding(
              padding: EdgeInsets.all(32),
              child: TvSyncDiagnosticsView(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('view.history'), findsOneWidget);
      for (var i = 0; i < 2; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
      }
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(copied, TvSyncDiagnostics.instance.report);
      expect(tester.takeException(), isNull);
    },
    skip: !tvSyncDiagnosticsEnabled,
  );

  testWidgets('remote can cancel an explicit restore without starting it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1280, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final before = TvSyncDiagnostics.instance.report;
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: EdgeInsets.all(32),
            child: TvSyncDiagnosticsView(),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 3; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
    }
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.text('Restore from WebDAV'.tl), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(TvSyncDiagnostics.instance.report, before);
    expect(tester.takeException(), isNull);
  });
}
