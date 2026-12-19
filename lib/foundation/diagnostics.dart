import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/diagnostic_redactor.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/metrickit.dart';
import 'package:venera/foundation/native_diagnostics.dart';
import 'package:venera/foundation/run_snapshots.dart';
import 'package:venera/foundation/session_guard.dart';

export 'package:venera/foundation/diagnostic_redactor.dart';

/// The text a user attaches to a bug report: where the app runs, how the run
/// in question ended, what it was doing, and its errors. Redacted.
abstract final class DiagnosticsReport {
  /// An issue body is rejected past 65536 characters.
  static const maxLength = 60000;

  static const _maxEntryLength = 2000;

  static const _maxContextEntries = 20;

  static const _maxContextLength = 200;

  static const _maxSystemReportLength = 24000;

  static String get platform =>
      '${Platform.operatingSystem} ${Platform.operatingSystemVersion} '
      '(${Abi.current()})';

  static String? _device;

  static bool _deviceRead = false;

  /// The device model, where it can be read without a native bridge.
  static Future<String?> device() async {
    if (!_deviceRead) {
      _device = await _readDevice();
      _deviceRead = true;
    }
    return _device;
  }

  static Future<String?> _readDevice() async {
    if (!Platform.isAndroid) return null;
    try {
      final parts = <String>[];
      for (final key in ['ro.product.manufacturer', 'ro.product.model']) {
        final result = await Process.run('getprop', [
          key,
        ]).timeout(const Duration(seconds: 2));
        final value = '${result.stdout}'.trim();
        if (value.isNotEmpty) parts.add(value);
      }
      return parts.isEmpty ? null : parts.join(' ');
    } catch (_) {
      return null;
    }
  }

  /// Names the user's installed scripts go by. They tend to name a site, and
  /// they turn up inside error messages.
  static List<String> _scriptNames() => [
    for (final source in ComicSource.all())
      if (source.filePath.endsWith('.js')) ...[source.name, source.key],
  ];

  /// The sync account: the address is caught as a URL, these are not.
  static List<String> _accountSecrets() {
    final webdav = appdata.settings['webdav'];
    return webdav is List ? webdav.skip(1).whereType<String>().toList() : [];
  }

  /// The report for an abnormal exit set aside earlier.
  ///
  /// [until] is the last record of the next abnormal exit on file, if any:
  /// system reports that arrived after it are about that one.
  static Future<String> forArchived(SessionReport report, {int? until}) async {
    var entries = const <LogItem>[];
    // A quarter of a megabyte at most, read on a tap.
    if (report.log.existsSync()) {
      entries = Log.parse(
        utf8.decode(report.log.readAsBytesSync(), allowMalformed: true),
      );
    }
    return build(
      appVersion: App.version,
      platform: platform,
      device: await device(),
      run: report.record,
      abnormal: true,
      endedBefore: report.endedAt ?? report.archivedAt,
      exitAt: report.endedAt,
      finding: report.finding,
      androidSdk: report.androidSdk,
      osExit: report.osExit,
      // Android's is on file from when the run was set aside. HarmonyOS
      // delivers its report some time after the next launch, so that one is
      // asked for now. Apple's arrive on a later launch and are kept by the
      // host; each belongs to the last run that ended before it arrived.
      systemReport: report.trace.existsSync()
          ? report.trace.readAsStringSync()
          : App.isOhos
          ? systemReportFor(
              await readOhosNativeRecords(),
              from: report.record.id,
              to: report.archivedAt,
            )
          : App.isIOS || App.isMacOS
          ? readSystemDiagnostics(
              Directory('${App.dataPath}/diagnostics'),
              from: report.record.lastRecordedAt,
              to: until,
            )
          : null,
      entries: entries,
      names: _scriptNames(),
      secrets: _accountSecrets(),
    );
  }

  static final _recordTime = RegExp(r'^APP_(?:CRASH|FREEZE): \{"time":(\d+)');

  /// The system's crash and freeze reports that fall within one run.
  ///
  /// The host keeps the last few across launches, so which run a report is
  /// about has to come from the time the system stamped on it.
  static String? systemReportFor(
    Iterable<String> records, {
    required int from,
    required int to,
  }) {
    final matching = records.where((record) {
      final time = int.tryParse(_recordTime.firstMatch(record)?[1] ?? '');
      return time != null && time >= from - 1000 && time <= to + 1000;
    }).toList();
    return matching.isEmpty ? null : matching.join('\n\n');
  }

  static Future<String> forCurrentRun() async => build(
    appVersion: App.version,
    platform: platform,
    device: await device(),
    run: SessionGuard.current,
    currentSamples: SessionGuard.snapshots?.samples,
    entries: Log.logs,
    names: _scriptNames(),
    secrets: _accountSecrets(),
  );

  static String build({
    required String appVersion,
    required String platform,
    String? device,
    SessionRecord? run,
    bool abnormal = false,
    int? endedBefore,
    int? exitAt,
    ExitFinding? finding,
    int? androidSdk,
    List<RunSample>? currentSamples,
    String? osExit,
    String? systemReport,
    Iterable<LogItem> entries = const [],
    Iterable<String> names = const [],
    Iterable<String> secrets = const [],
    DateTime? now,
  }) {
    final redactor = Redactor(names: names, secrets: secrets);
    final buffer = StringBuffer()
      ..writeln('VeneraX diagnostics')
      ..writeln('App version: ${run?.version ?? appVersion}')
      ..writeln('Platform: $platform');
    if (device != null) buffer.writeln('Device: $device');
    buffer.writeln('Exported at: ${now ?? DateTime.now()}');

    if (run != null) {
      final samples = currentSamples ?? run.samples;
      final last = samples.isNotEmpty && samples.last.at > run.lastAt
          ? samples.last.at
          : run.lastAt;
      buffer
        ..writeln()
        ..writeln(
          abnormal ? '== Run that ended abnormally ==' : '== Current run ==',
        )
        ..writeln('Started: ${DateTime.fromMillisecondsSinceEpoch(run.id)}')
        ..writeln('Last recorded: ${_offset(last - run.id)}')
        ..writeln(
          'State: ${switch (run.presence) {
            SessionRecord.front => 'in use',
            SessionRecord.away => 'not on screen',
            _ => 'launching',
          }}',
        )
        ..writeln(
          'In progress: ${run.active.isEmpty ? 'nothing recorded' : redactor.redact(run.active.join(', '))}',
        );
      if (finding != null) buffer.writeln('Assessment: ${finding.label}');
      if (exitAt != null) {
        buffer.writeln(
          'Exit time: ${DateTime.fromMillisecondsSinceEpoch(exitAt)}',
        );
      }
      if (androidSdk != null) {
        buffer.writeln('Android API: $androidSdk');
        if (androidSdk < 30) {
          buffer.writeln(
            'System process exit history unavailable on this Android version.',
          );
        }
      }
      if (run.safeMode) buffer.writeln('Safe mode: yes');
      if (osExit != null) {
        buffer.writeln('System exit reason: ${redactor.redact(osExit)}');
      }
      if (run.steps.isNotEmpty) {
        buffer.writeln('Steps:');
        for (final step in run.steps) {
          buffer.writeln(
            '  ${_offset(step.at - run.id)} ${redactor.redact(step.name)}',
          );
        }
      }
      if (samples.isNotEmpty) {
        buffer
          ..writeln()
          ..writeln('== Runtime samples (last 60 s, changes only) ==');
        for (final sample in samples) {
          final fields = sample.values.entries.map(
            (e) => '${e.key}=${e.value}',
          );
          buffer.writeln(
            '  ${_offset(sample.at - run.id)} ${fields.join(' ')}',
          );
        }
      }
    }

    if (systemReport != null) {
      // The stack is at the top of a system report; what follows it are
      // registers, memory maps and log lines.
      var text = redactor.redact(systemReport);
      if (text.length > _maxSystemReportLength) {
        text = '${text.substring(0, _maxSystemReportLength)}...';
      }
      buffer
        ..writeln()
        ..writeln('== System crash report ==')
        ..writeln(text);
    }

    // A previous run's file can hold entries from before or after that run.
    final from = abnormal && run != null ? run.id - 2000 : null;
    final shown = entries.where((entry) {
      // Native logs may be split mid-secret and refer to an earlier run.
      // Only include the complete, time-matched report above.
      if (entry.title == 'HarmonyOS native diagnostics') return false;
      final at = entry.time.millisecondsSinceEpoch;
      if (from != null && at < from) return false;
      if (endedBefore != null && at > endedBefore) return false;
      return true;
    }).toList();
    // Scripts print whatever they like; none of it is the app's to publish.
    final own = shown.where((entry) => entry.title != 'JS Console').toList();
    final omitted = shown.length - own.length;

    final important = <String>[];
    var room = maxLength - buffer.length - 2000;
    var dropped = 0;
    for (final entry in own.reversed) {
      if (entry.level == LogLevel.info) continue;
      final text = _format(entry, redactor, _maxEntryLength);
      if (text.length > room) {
        dropped++;
        continue;
      }
      room -= text.length;
      important.add(text);
    }
    final context = own
        .where((entry) => entry.level == LogLevel.info)
        .toList()
        .reversed
        .take(_maxContextEntries)
        .map((entry) => _format(entry, redactor, _maxContextLength))
        .toList();

    buffer
      ..writeln()
      ..writeln('== Errors and warnings (${important.length}) ==');
    if (dropped > 0) buffer.writeln('($dropped older entries left out)');
    important.reversed.forEach(buffer.write);
    if (context.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln('== Last other entries ==');
      context.reversed.forEach(buffer.write);
    }
    if (omitted > 0) {
      buffer
        ..writeln()
        ..writeln('($omitted entries printed by scripts left out)');
    }
    final text = buffer.toString();
    return text.length <= maxLength
        ? text
        : '${text.substring(0, maxLength - 3)}...';
  }

  static String _offset(int milliseconds) =>
      '+${(milliseconds / 1000).toStringAsFixed(3)}s';

  static String _format(LogItem entry, Redactor redactor, int limit) {
    var content = entry.content;
    if (entry.title == 'Network') {
      // The first lines say which request failed and how; what follows are
      // the headers and the body the server sent.
      content = content
          .split('\n')
          .takeWhile((line) => !line.startsWith('headers:'))
          .take(3)
          .join('\n');
    }
    content = redactor.redact(content);
    if (content.length > limit) content = '${content.substring(0, limit)}...';
    return '${entry.level.name} ${redactor.redact(entry.title)} ${entry.time}\n$content\n\n';
  }
}
