import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/portable_storage.dart';
import 'package:venera/pages/portable_startup.dart';
import 'package:venera/utils/translations.dart';

class _HeldCopy extends PortableStorage {
  _HeldCopy() : super(Directory('test'));
  final release = Completer<void>();
  late void Function(CopyProgress) notify;
  int attempts = 0;
  bool requirePin = false;

  @override
  Future<void> copyFrom(
    StoragePaths source,
    void Function(CopyProgress) onProgress, {
    Future<void> Function(Map<String, dynamic>)? unlock,
  }) async {
    attempts++;
    if (requirePin) {
      await unlock!({
        'appLockType': 'pin',
        'appLockCredential': {
          'salt': 'test',
          'hash': sha256.convert(utf8.encode('test::1234')).toString(),
        },
      });
    }
    notify = onProgress;
    await release.future;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    await Future.wait([AppTranslation.init(), AppTranslation.init()]);
  });
  setUp(() => appdata.settings['language'] = 'zh-CN');

  test('retry and main app share one initialized translation table', () async {
    final table = AppTranslation.translations;
    await AppTranslation.init();
    expect(AppTranslation.translations, same(table));
  });

  testWidgets('PIN cancellation and retry restore previous lock settings', (
    tester,
  ) async {
    final storage = _HeldCopy()..requirePin = true;
    final choices = <bool>[];
    appdata.settings['appLockType'] = 'biometric';
    appdata.settings['appLockCredential'] = null;
    await tester.pumpWidget(
      MaterialApp(
        home: PortableStartupPage(
          storage: storage,
          source: (data: 'source', cache: 'cache'),
          onChoice: choices.add,
        ),
      ),
    );
    await tester.tap(find.text('复制现有数据'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), '0000');
    await tester.tap(find.text('Unlock'.tl));
    await tester.pump();
    expect(find.text('Incorrect'.tl), findsOneWidget);
    expect(choices, isEmpty);
    await tester.tap(find.text('Cancel'.tl));
    await tester.pumpAndSettle();
    expect(appdata.settings['appLockType'], 'biometric');
    expect(appdata.settings['appLockCredential'], isNull);
    expect(choices, isEmpty);
    await tester.tap(find.text('复制现有数据'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.enterText(find.byType(TextField), '1234');
    await tester.tap(find.text('Unlock'.tl));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(appdata.settings['appLockCredential'], isNull);
    expect(choices, isEmpty);
    storage.release.complete();
    await tester.pump();
    expect(choices, [true]);
  });

  testWidgets(
    'copy shows progress, blocks reentry and waits for verification',
    (tester) async {
      final storage = _HeldCopy();
      final choices = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PortableStartupPage(
            storage: storage,
            source: (data: 'source', cache: 'cache'),
            onChoice: choices.add,
          ),
        ),
      );
      expect(storage.attempts, 0);
      final action = find.text('复制现有数据');
      await tester.tap(action);
      await tester.tap(action);
      await tester.pump();
      expect(storage.attempts, 1);
      expect(find.byType(FilledButton), findsNothing);
      expect(find.text('使用系统数据'), findsNothing);
      storage.notify((done: 5, total: 10, verifying: false));
      await tester.pump();
      expect(find.text('50%'), findsOneWidget);
      expect(find.text('正在复制数据…'), findsOneWidget);
      storage.notify((done: 10, total: 10, verifying: true));
      await tester.pump();
      expect(find.text('正在核对复制的数据…'), findsOneWidget);
      expect(choices, isEmpty);
      storage.release.complete();
      await tester.pump();
      expect(choices, [true]);
    },
  );

  testWidgets(
    'failure requires a choice and supports returning to system data',
    (tester) async {
      final storage = _HeldCopy();
      final choices = <bool>[];
      await tester.pumpWidget(
        MaterialApp(
          home: PortableStartupPage(
            storage: storage,
            source: (data: 'source', cache: 'cache'),
            onChoice: choices.add,
          ),
        ),
      );
      await tester.tap(find.text('复制现有数据'));
      storage.release.completeError(const FileSystemException('disk full'));
      await tester.pumpAndSettle();
      expect(choices, isEmpty);
      expect(find.text('重试'), findsOneWidget);
      expect(find.textContaining('未改动原数据'), findsOneWidget);
      await tester.tap(find.text('使用系统数据'));
      await tester.pump();
      expect(choices, [false]);
    },
  );
}
