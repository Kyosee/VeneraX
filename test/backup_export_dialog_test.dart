import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/import_tasks.dart';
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
        final error = find.text('Backup export failed');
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
        expect(find.text('data.venera'), findsOneWidget);
        expect(find.byIcon(Icons.error_outline_rounded), findsOneWidget);
        await tester.tap(find.text('Got it'));
        await tester.pumpAndSettle();
        expect(find.byType(ContentDialog), findsNothing);
        expect(tester.takeException(), isNull);
        file.deleteSync();
      }
    },
  );

  testWidgets(
    'background import reopens the same task; applying cannot be canceled',
    (tester) async {
      final manager = ImportTaskManager.instance;
      final task = ImportTask(
        id: 'active',
        fileName: 'library.venera',
        filePath: '',
        isPica: false,
        createdAt: DateTime(2026),
        phase: ImportPhase.extracting,
        extractedBytes: 1048576,
      );
      manager.currentTasks.add(task);
      addTearDown(() => manager.currentTasks.remove(task));
      await tester.pumpWidget(
        MaterialApp(
          home: const Scaffold(
            body: DataSyncSettings(section: 'Data import & export'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reopen = find.text('View import progress');
      await tester.ensureVisible(reopen);
      await tester.tap(reopen);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 250));
      expect(
        tester
            .widget<LinearProgressIndicator>(
              find.byType(LinearProgressIndicator),
            )
            .value,
        isNull,
      );
      expect(find.textContaining('Extracted'), findsOneWidget);
      await tester.tap(find.text('Run in background'));
      await tester.pumpAndSettle();
      expect(manager.currentTasks.single, same(task));
      expect(find.byType(ContentDialog), findsNothing);
      task.phase = ImportPhase.applying;
      await tester.tap(reopen);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<OutlinedButton>(
              find.widgetWithText(OutlinedButton, 'Cancel import'),
            )
            .onPressed,
        isNull,
      );
      expect(find.textContaining('%'), findsNothing);
      await tester.tap(find.text('Run in background'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
