import 'dart:convert';
import 'dart:io';
import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/components/components.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/session_guard.dart';
import 'package:venera/pages/crash_history_page.dart';
import 'package:venera/pages/diagnostics_page.dart';
import 'package:venera/utils/translations.dart';

/// The page is where the user checks, before anything leaves the device, what
/// a report contains: the run that ended abnormally comes up first, already
/// redacted, and the current run is one tap away.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory dir;
  String? clipboard;

  setUpAll(() async {
    await AppTranslation.init();
  });

  setUp(() async {
    appdata.settings['language'] = 'en-US';
    Log.clear();
    clipboard = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'Clipboard.setData') {
            clipboard = (call.arguments as Map)['text'] as String;
          }
          return null;
        });

    dir = Directory.systemTemp.createTempSync('diagnostics-page-');
    App.dataPath = dir.path;
    final reports = Directory('${dir.path}/diagnostics')..createSync();
    final crashed = SessionRecord(
      id: DateTime(2026, 11, 20, 9).millisecondsSinceEpoch,
      version: '1.2.3',
      presence: SessionRecord.front,
      active: ['reader'],
    );
    File('${reports.path}/${crashed.id}.json').writeAsStringSync(
      jsonEncode({
        ...crashed.toJson(),
        'archivedAt': DateTime(2026, 11, 20, 10).millisecondsSinceEpoch,
      }),
    );
    File('${reports.path}/${crashed.id}.log').writeAsStringSync(
      LogItem(
        LogLevel.error,
        'Reader',
        'decode failed for https://example.com/a/1.webp',
        DateTime(2026, 11, 20, 9, 30),
      ).toString(),
    );
    await SessionGuard.start(
      directory: dir,
      version: '1.2.4',
      bootTime: () => 1000,
      observeLifecycle: false,
    );
  });

  tearDown(() {
    SessionGuard.reset();
    dir.deleteSync(recursive: true);
  });

  Future<void> open(WidgetTester tester, {String? reportId}) async {
    await tester.pumpWidget(
      MaterialApp(
        builder: (context, child) => OverlayWidget(child!),
        home: DiagnosticsPage(reportId: reportId),
      ),
    );
    await tester.pump();
  }

  testWidgets('opens on the abnormal exit, already redacted', (tester) async {
    await open(tester);

    expect(find.textContaining('== Run that ended abnormally =='), findsOne);
    expect(find.textContaining('App version: 1.2.3'), findsOne);
    expect(find.textContaining('In progress: reader'), findsOne);
    expect(find.textContaining('https://site-1/….webp'), findsOne);
    expect(find.textContaining('example.com'), findsNothing);
    expect(find.text('11-20 09:00'), findsOne);
    expect(find.text('This run'), findsOne);
  });

  testWidgets(
    'history shows uncertainty and opens the matching redacted preview',
    (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(const MaterialApp(home: CrashHistoryPage()));
      await tester.pumpAndSettle();
      expect(find.textContaining('Last recorded 2026-11-20 09:00'), findsOne);
      await tester.tap(find.byType(SwitchListTile));
      await tester.pumpAndSettle();
      expect(SessionGuard.snapshots!.detailed.value, isTrue);
      await tester.pump(const Duration(minutes: 10));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      final tile = find.text('Unexpected exit, cause unknown');
      await tester.ensureVisible(tile);
      await tester.tap(tile);
      await tester.pumpAndSettle();
      expect(find.byType(DiagnosticsPage), findsOne);
      expect(find.textContaining('== Run that ended abnormally =='), findsOne);
      expect(find.textContaining('example.com'), findsNothing);
      expect(find.text('Share'), findsOne);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('history asks before removing one or all reports', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: CrashHistoryPage()));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Delete this report'));
    await tester.pumpAndSettle();
    expect(
      find.text('Delete this report and its attachments from this device?'),
      findsOne,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(SessionGuard.reports(), hasLength(1));
    await tester.tap(find.byTooltip('Clear crash history'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Delete all saved crash reports and their attachments from this device?',
      ),
      findsOne,
    );
    await tester.tap(find.text('Clear'));
    final empty = find.text('No crashes or unexpected exits recorded');
    for (var i = 0; i < 100 && empty.evaluate().isEmpty; i++) {
      await tester.pump(const Duration(milliseconds: 50));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
    }
    await tester.pumpAndSettle();
    expect(find.text('No crashes or unexpected exits recorded'), findsOne);
    expect(SessionGuard.reports(), isEmpty);
  });

  testWidgets(
    'an empty history can still clear damaged files and attachments',
    (tester) async {
      final report = SessionGuard.reports().single;
      final metadata = File('${dir.path}/diagnostics/${report.record.id}.json');
      metadata.writeAsStringSync('{"id":');
      await tester.pumpWidget(const MaterialApp(home: CrashHistoryPage()));
      await tester.pumpAndSettle();
      expect(find.text('No crashes or unexpected exits recorded'), findsOne);
      await tester.tap(find.byTooltip('Clear crash history'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Clear'));
      for (
        var i = 0;
        i < 100 && (metadata.existsSync() || report.log.existsSync());
        i++
      ) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pumpAndSettle();
      expect(metadata.existsSync(), isFalse);
      expect(report.log.existsSync(), isFalse);
    },
  );

  testWidgets(
    'older reports and the current run are accessible by mouse and keyboard',
    (tester) async {
      tester.view.physicalSize = const Size(500, 600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final oldest = SessionGuard.reports().single;
      for (var i = 1; i <= 4; i++) {
        final id = oldest.record.id + i * 3600000;
        File(
          '${dir.path}/diagnostics/$id.json',
        ).writeAsStringSync(jsonEncode(SessionRecord(id: id, version: '2')));
      }
      await open(tester, reportId: '${oldest.record.id}');
      await tester.pumpAndSettle();
      final current = find.text('This run').hitTestable();
      final requested = find.text('11-20 09:00').hitTestable();
      expect(requested, findsOne);
      expect(current, findsOne);
      Focus.of(tester.element(current)).requestFocus();
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      await tester.pumpAndSettle();
      expect(find.textContaining('== Current run =='), findsOne);
      await tester.tap(requested, kind: PointerDeviceKind.mouse);
      await tester.pumpAndSettle();
      expect(find.textContaining('App version: 1.2.3'), findsOne);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('a deleted report link never shows another run', (tester) async {
    await open(tester, reportId: '123');
    expect(find.text('Failed to build the report'), findsOne);
    expect(
      find.textContaining('== Run that ended abnormally =='),
      findsNothing,
    );
    expect(
      tester
          .widget<OutlinedButton>(find.widgetWithText(OutlinedButton, 'Save'))
          .onPressed,
      isNull,
    );
  });

  testWidgets('startup notice opens the pending report once', (tester) async {
    final pending = SessionGuard.reports().single.record.id;
    SessionGuard.current!.pendingReport = '$pending';
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: App.rootNavigatorKey,
        builder: (context, child) => OverlayWidget(child!),
        home: const Scaffold(body: Text('home')),
      ),
    );
    showAbnormalExitNotice();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(SessionGuard.current!.pendingReport, isNull);
    await tester.tap(find.text('View'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<DiagnosticsPage>(find.byType(DiagnosticsPage)).reportId,
      '$pending',
    );
    expect(find.textContaining('In progress: reader'), findsOne);
    showAbnormalExitNotice();
    await tester.pump(const Duration(seconds: 2));
    await tester.pumpAndSettle();
    expect(find.text('View'), findsNothing);
  });

  testWidgets('compact landscape preview fits with large text', (tester) async {
    tester.view.physicalSize = const Size(568, 320);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    tester.platformDispatcher.textScaleFactorTestValue = 1.4;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await open(tester);
    expect(find.text('Copy').hitTestable(), findsOne);
    expect(tester.takeException(), isNull);
  });

  testWidgets('the current run is one tap away and copies as shown', (
    tester,
  ) async {
    Log.error('Sync', 'upload failed for someone@example.com');
    await open(tester);

    await tester.tap(find.text('This run'));
    await tester.pump();
    await tester.pump();
    expect(find.textContaining('== Current run =='), findsOne);
    expect(find.textContaining('App version: 1.2.4'), findsOne);
    expect(find.textContaining('upload failed for <email>'), findsOne);

    await tester.tap(find.text('Copy'));
    await tester.pump();
    expect(clipboard, contains('== Current run =='));
    expect(clipboard, isNot(contains('someone@example.com')));
    expect(find.text('Copied'), findsOne);
    // Let the toast expire.
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets(
    'Windows share keeps only the redacted preview for a delayed reader',
    (tester) async {
      const channel = MethodChannel('dev.fluttercommunity.plus/share');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Map? args;
      messenger.setMockMethodCallHandler(channel, (call) async {
        expect(call.method, 'share');
        args = call.arguments as Map;
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      await open(tester);
      final preview = tester
          .widget<SelectableText>(find.byType(SelectableText))
          .data;
      await tester.tap(find.text('Share'));
      for (var i = 0; i < 100 && args == null; i++) {
        await tester.pump(const Duration(milliseconds: 50));
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 5)),
        );
      }
      await tester.pumpAndSettle();
      expect(args, isNotNull);
      expect(args!['originWidth'], greaterThan(0));
      final attachment = File((args!['paths'] as List).single as String);
      expect(
        attachment.uri.pathSegments,
        containsAllInOrder(['diagnostics', 'exports']),
      );
      expect(attachment.readAsStringSync(), preview);
      expect(preview, isNot(contains('example.com')));
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'Linux offers copy and save without a file share action',
    (tester) async {
      await open(tester);
      expect(find.text('Copy'), findsOne);
      expect(find.text('Save'), findsOne);
      expect(find.text('Share'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.linux),
  );

  testWidgets('with nothing on record it shows the current run', (
    tester,
  ) async {
    Directory('${dir.path}/diagnostics').deleteSync(recursive: true);
    await open(tester);

    expect(find.textContaining('== Current run =='), findsOne);
    expect(find.text('This run'), findsNothing);
  });

  testWidgets('on Apple systems a run shows the system reports that arrived '
      'before the next failure', (tester) async {
    final reports = '${dir.path}/diagnostics';
    final later = SessionRecord(
      id: DateTime(2026, 11, 20, 11).millisecondsSinceEpoch,
      version: '1.2.3',
      presence: SessionRecord.front,
      lastAt: DateTime(2026, 11, 20, 11, 5).millisecondsSinceEpoch,
    );
    File('$reports/${later.id}.json').writeAsStringSync(
      jsonEncode({
        ...later.toJson(),
        'archivedAt': DateTime(2026, 11, 20, 12).millisecondsSinceEpoch,
      }),
    );
    void delivery(DateTime arrived, String binary) {
      File(
        '$reports/system-${arrived.millisecondsSinceEpoch}-0.json',
      ).writeAsStringSync(
        jsonEncode({
          'crashDiagnostics': [
            {
              'callStackTree': {
                'callStacks': [
                  {
                    'threadAttributed': true,
                    'callStackRootFrames': [
                      {'binaryName': binary, 'offsetIntoBinaryTextSegment': 1},
                    ],
                  },
                ],
              },
            },
          ],
        }),
      );
    }

    // Each arrives on the launch after its crash.
    delivery(DateTime(2026, 11, 20, 10), 'FirstCrash');
    delivery(DateTime(2026, 11, 20, 12), 'SecondCrash');

    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    try {
      await open(tester);
      expect(find.textContaining('#00 SecondCrash +1'), findsOne);
      expect(find.textContaining('FirstCrash'), findsNothing);

      await tester.tap(find.text('11-20 09:00'));
      await tester.pump();
      await tester.pump();
      expect(find.textContaining('#00 FirstCrash +1'), findsOne);
      expect(find.textContaining('SecondCrash'), findsNothing);
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
