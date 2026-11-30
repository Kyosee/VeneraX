import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late String previousDataPath;
  late String previousCachePath;

  setUpAll(() async {
    await AppTranslation.init();
  });

  setUp(() async {
    previousDataPath = App.dataPath;
    previousCachePath = App.cachePath;
    root = await Directory.systemTemp.createTemp('venera-backup-dialog-');
    App.dataPath = root.path;
    App.cachePath = '${root.path}/cache';
    await Directory(App.cachePath).create(recursive: true);
    appdata.settings['language'] = 'en-US';
    appdata.settings['disableSyncFields'] = '';
  });

  tearDown(() async {
    DataSync.instance?.dispose();
    DataSync.instance = null;
    App.dataPath = previousDataPath;
    App.cachePath = previousCachePath;
    await root.delete(recursive: true);
  });

  testWidgets(
    'failed exports dismiss progress and identify the current damaged store',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: App.rootNavigatorKey,
          builder: (_, child) => OverlayWidget(child!),
          home: const Scaffold(
            body: DataSyncSettings(section: 'Data import & export'),
          ),
        ),
      );
      await tester.pumpAndSettle();

      for (final name in ['cookie.db', 'history.db']) {
        final file = File('${root.path}/$name')
          ..writeAsStringSync('not a database');
        await tester.tap(find.text('Export').first);
        await tester.pump();
        expect(find.byType(LinearProgressIndicator), findsOneWidget);

        // SQLite runs on a real isolate; pump the UI between its replies.
        final error = find.text('Export failed');
        final clock = Stopwatch()..start();
        while (error.evaluate().isEmpty &&
            clock.elapsed < const Duration(seconds: 10)) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(error, findsOneWidget);
        await tester.pumpAndSettle();
        expect(find.byType(LinearProgressIndicator), findsNothing);
        expect(find.textContaining(name), findsOneWidget);
        await tester.tap(find.text('OK'));
        await tester.pumpAndSettle();
        expect(find.byType(ContentDialog), findsNothing);
        expect(tester.takeException(), isNull);
        file.deleteSync();
      }
    },
  );
}
