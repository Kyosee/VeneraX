import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/session_guard.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late Directory dir;

  setUp(() {
    root = Directory.systemTemp.createTempSync('crash-history-');
    App.dataPath = root.path;
    App.externalStoragePath = root.path;
    dir = Directory('${root.path}/diagnostics')..createSync();
  });

  tearDown(() {
    SessionGuard.reset();
    root.deleteSync(recursive: true);
  });

  File write(String name, [String text = 'test']) =>
      File('${dir.path}/$name')..writeAsStringSync(text);

  void archive(int id, {String? reason, int? exitAt, String? warning}) {
    final record = SessionRecord(
      id: id,
      version: '1',
      steps: [if (warning != null) (at: id, name: warning)],
    );
    write(
      '$id.json',
      jsonEncode({
        ...record.toJson(),
        if (reason != null) 'osExit': reason,
        if (exitAt != null) 'endedAt': exitAt,
      }),
    );
  }

  test(
    'distinguishes system reports, circumstantial evidence and unknowns',
    () {
      archive(1, reason: 'LOW_MEMORY (3)', warning: 'memory.pressure');
      archive(2, reason: 'ANR (6)');
      archive(3, reason: 'CPP_CRASH (3)');
      archive(4, warning: 'memory.pressure');
      archive(5, warning: 'memory.pressure', exitAt: 65000);
      archive(6, warning: 'dart.unhandled');
      archive(7, reason: 'UNKNOWN (0)');
      final reports = SessionGuard.reports();
      expect(reports.reversed.map((r) => r.finding), [
        ExitFinding.lowMemory,
        ExitFinding.freeze,
        ExitFinding.crash,
        ExitFinding.memoryPressure,
        ExitFinding.unknown,
        ExitFinding.exception,
        ExitFinding.unknown,
      ]);
      expect(reports[2].displayTime, 65000);
    },
  );

  test(
    'deleting one report removes its attachments without reassigning them',
    () async {
      archive(100);
      archive(200);
      archive(300);
      final saved = write('system-120-0.json');
      final later = write('system-302-0.json');
      final removed = [
        write('system-205-0.json'),
        write('200.log'),
        write('200.trace.txt'),
      ];
      write('250.json', '{"id":');
      write('260.json', '{"id":200,"version":"invalid"}');
      expect(SessionGuard.reports().map((r) => r.record.id), [300, 200, 100]);
      await SessionGuard.deleteReport(200);
      expect(SessionGuard.reports().map((r) => r.record.id), [300, 100]);
      expect(removed.any((file) => file.existsSync()), isFalse);
      expect(saved.existsSync(), isTrue);
      expect(later.existsSync(), isTrue);
      write('1.log');
      write('current.samples');
      write('current.samples.tmp');
      write('other.json');
      await SessionGuard.clearReports();
      expect(
        dir.listSync().map((file) => file.uri.pathSegments.last),
        unorderedEquals([
          'current.samples',
          'current.samples.tmp',
          'other.json',
        ]),
      );
    },
  );

  test('deletion waits for the trace and cancels a pending reminder', () async {
    final trace = Completer<String?>();
    final previous = SessionRecord(
      id: 50,
      version: '1',
      presence: SessionRecord.front,
    );
    File('${root.path}/session.json').writeAsStringSync(jsonEncode(previous));
    await SessionGuard.start(
      directory: root,
      version: '1',
      bootTime: () => 1,
      osExit: () async => (crashed: true, description: 'SIGSEGV', at: 500),
      osTrace: () => trace.future,
      observeLifecycle: false,
    );
    final archive = SessionGuard.archivePreviousRun();
    final deletion = SessionGuard.deleteReport(50);
    trace.complete('private stack');
    await Future.wait([archive, deletion]);
    expect(SessionGuard.reports(), isEmpty);
    expect(SessionGuard.takePendingReport(), isNull);
    expect(dir.listSync(), isEmpty);
  });
}
