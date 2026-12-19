import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/run_snapshots.dart';
import 'package:venera/foundation/session_guard.dart';

enum _Mode { galleryRightToLeft }

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late RunSnapshots recorder;
  var second = 0;

  setUp(() {
    directory = Directory.systemTemp.createTempSync('venera-samples-');
    second = 0;
    recorder = RunSnapshots(
      directory,
      1000,
      () => true,
      freeMemory: () async => 512 << 20,
      now: () => DateTime.fromMillisecondsSinceEpoch(1000 + second * 1000),
    )..tasks = () => (downloads: 2, translating: 1, queued: 3);
    recorder.readers.add(
      () => (
        mode: _Mode.galleryRightToLeft,
        page: second + 1,
        width: 2160,
        height: 3840,
      ),
    );
  });

  tearDown(() {
    SessionGuard.reset();
    recorder.dispose();
    directory.deleteSync(recursive: true);
  });

  test(
    'only the last minute survives a restart, under the file size cap',
    () async {
      for (second = 0; second < 80; second++) {
        await recorder.capture();
      }
      final file = File('${directory.path}/current.samples');
      expect(file.lengthSync(), lessThan(64 * 1024));
      final saved = RunSnapshots.take(directory, 1000);
      expect(saved, hasLength(61));
      expect(saved.first.at, 20000);
      final latest = saved.last.values;
      expect(latest['page'], 80);
      expect(latest['mode'], 'galleryRightToLeft');
      expect(latest['height'], 3840);
      expect(latest['freeMiB'], 512);
      expect(latest['rssMiB'], greaterThan(0));
      expect(latest['pending'], isNotNull);
      expect(latest['downloads'], 2);
      expect(latest['translating'], 1);
      expect(latest['queued'], 3);
      expect(latest['sync'], 1);
      expect(file.existsSync(), isFalse);
    },
  );

  test(
    'a missing platform reading or damaged snapshot does not lose a run',
    () async {
      final other = RunSnapshots(
        directory,
        1000,
        () => false,
        freeMemory: () async => throw UnsupportedError('unavailable'),
      );
      addTearDown(other.dispose);
      await other.capture();
      expect(other.samples.single.values.containsKey('freeMiB'), isFalse);
      expect(RunSnapshots.take(directory, 999), isEmpty);
      File('${directory.path}/current.samples').writeAsStringSync('{"id":');
      expect(RunSnapshots.take(directory, 1000), isEmpty);
      final old = SessionRecord.fromJson({
        'id': 1000,
        'version': '1',
        'samples': [
          null,
          {'at': 1, 'mode': 'private', 'page': 3, 'url': 'private'},
        ],
      });
      expect(old.samples.single.values, {'page': 3});
      expect(jsonEncode(old), isNot(contains('private')));
    },
  );

  testWidgets('detailed sampling automatically returns to normal', (
    tester,
  ) async {
    recorder.setDetailed(true);
    await tester.pump(const Duration(minutes: 9));
    expect(recorder.detailed.value, isTrue);
    await tester.pump(const Duration(minutes: 1));
    expect(recorder.detailed.value, isFalse);
  });

  test('only the matching foreground session inherits the samples', () async {
    Future<void> launch() => SessionGuard.start(
      directory: directory,
      version: '1',
      bootTime: () => 10,
      osExit: () async => null,
      observeLifecycle: false,
    );
    await launch();
    SessionGuard.onLifecycle(AppLifecycleState.resumed);
    SessionGuard.begin('sync.upload');
    await SessionGuard.snapshots!.capture();
    final file = File('${directory.path}/session.json');
    expect(jsonDecode(file.readAsStringSync()), isNot(contains('samples')));
    SessionGuard.reset();
    await launch();
    expect(SessionGuard.previous!.samples, isNotEmpty);
    expect(SessionGuard.current!.samples, isEmpty);
    await SessionGuard.snapshots!.capture();
    SessionGuard.markCleanExit();
    SessionGuard.onLifecycle(AppLifecycleState.paused);
    SessionGuard.reset();
    await launch();
    expect(SessionGuard.previousExit, PreviousExit.clean);
    expect(SessionGuard.previous!.samples, isEmpty);
  });

  test('an error burst is persisted once with no exception contents', () async {
    await SessionGuard.start(
      directory: directory,
      version: '1',
      bootTime: () => 10,
      osExit: () async => null,
      observeLifecycle: false,
    );
    for (var i = 0; i < 20; i++) {
      SessionGuard.recordError(StateError('private title https://example.com'));
    }
    final file = File('${directory.path}/session.json');
    final text = file.readAsStringSync();
    expect(text, isNot(contains('private')));
    expect('dart.unhandled'.allMatches(text), hasLength(1));
    final saved = File('${directory.path}/diagnostics/current.samples');
    for (var i = 0; i < 100 && !saved.existsSync(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(saved.existsSync(), isTrue);
  });
}
