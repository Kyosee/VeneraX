import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show AppExitResponse;

import 'package:flutter/foundation.dart' show compute;
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/boot_time.dart';
import 'package:venera/foundation/diagnostic_redactor.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/metrickit.dart';
import 'package:venera/foundation/native_diagnostics.dart';
import 'package:venera/foundation/run_snapshots.dart';

/// How the previous run ended, as far as this one can tell.
enum PreviousExit {
  /// No readable record: a first run, or a file cut short by power loss.
  unknown,

  /// The app closed itself.
  clean,

  /// It was not on screen. The system reclaiming it and the user swiping it
  /// away or ending its task look identical from here, and none is a crash.
  background,

  /// The device has booted since, so losing power or shutting down explains it.
  deviceRestarted,

  /// Another version left the record; a report about it would be out of date.
  appUpdated,

  /// It ended while in use and nothing else explains it.
  suspectedCrash,
}

typedef SessionStep = ({int at, String name});

/// What one run leaves on disk for the next one to judge.
class SessionRecord {
  SessionRecord({
    required this.id,
    required this.version,
    this.bootAt,
    this.presence = unknown,
    this.everFront = false,
    this.settled = false,
    this.clean = false,
    this.recovery = false,
    this.safeMode = false,
    int? lastAt,
    List<String>? active,
    List<SessionStep>? steps,
    List<RunSample>? samples,
    this.earlyFailures = 0,
    this.fragile = false,
    this.pendingReport,
  }) : lastAt = lastAt ?? id,
       active = active ?? [],
       steps = steps ?? [],
       samples = samples ?? [];

  static const front = 'front';
  static const away = 'away';
  static const unknown = 'unknown';

  /// When the run started, in milliseconds since the epoch.
  final int id;

  final String version;

  /// See [bootTimeMillis].
  final int? bootAt;

  /// [front] while the user is looking at the app, [away] once they are not,
  /// [unknown] before the platform has reported either.
  String presence;

  bool everFront;

  /// The run outlived [SessionGuard.settleAfter].
  bool settled;

  /// The app was closing itself when this was written.
  bool clean;

  /// The recovery page was up: nothing that could crash was running.
  bool recovery;

  bool safeMode;

  /// When the record was last written. Not a heartbeat: the run may have
  /// lasted much longer.
  int lastAt;

  /// What was in progress.
  final List<String> active;

  final List<SessionStep> steps;

  /// Attached at archival only. A live run writes its samples independently.
  final List<RunSample> samples;

  int get lastRecordedAt =>
      samples.isNotEmpty && samples.last.at > lastAt ? samples.last.at : lastAt;

  /// Runs in a row, before this one, that ended abnormally before settling.
  int earlyFailures;

  /// Recovery has been offered and no ordinary run has settled since.
  bool fragile;

  /// The archived abnormal exit the user has not been told about yet.
  String? pendingReport;

  Map<String, dynamic> toJson() => {
    'id': id,
    'version': version,
    'bootAt': bootAt,
    'presence': presence,
    'everFront': everFront,
    'settled': settled,
    'clean': clean,
    'recovery': recovery,
    'safeMode': safeMode,
    'lastAt': lastAt,
    if (samples.isNotEmpty) 'samples': samples,
    'active': active,
    'steps': [
      for (final step in steps) [step.at, step.name],
    ],
    'earlyFailures': earlyFailures,
    'fragile': fragile,
    'pendingReport': pendingReport,
  };

  factory SessionRecord.fromJson(Map<String, dynamic> json) => SessionRecord(
    id: json['id'] as int,
    version: json['version'] as String,
    bootAt: json['bootAt'] as int?,
    presence: json['presence'] as String? ?? unknown,
    everFront: json['everFront'] == true,
    settled: json['settled'] == true,
    clean: json['clean'] == true,
    recovery: json['recovery'] == true,
    safeMode: json['safeMode'] == true,
    lastAt: json['lastAt'] as int?,
    samples: RunSample.decode(json['samples']),
    active: [...(json['active'] as List? ?? const []).whereType<String>()],
    steps: [
      for (final step in json['steps'] as List? ?? const [])
        if (step is List &&
            step.length == 2 &&
            step[0] is int &&
            step[1] is String)
          (at: step[0] as int, name: step[1] as String),
    ],
    earlyFailures: json['earlyFailures'] as int? ?? 0,
    fragile: json['fragile'] == true,
    pendingReport: json['pendingReport'] as String?,
  );

  /// Null for a missing or damaged file. Power loss can cut a write short, and
  /// that must read as "nothing known", never as an error.
  static SessionRecord? tryRead(File file) {
    try {
      if (!file.existsSync()) return null;
      final json = jsonDecode(file.readAsStringSync());
      return json is Map<String, dynamic> ? SessionRecord.fromJson(json) : null;
    } catch (_) {
      return null;
    }
  }
}

/// An abnormal exit set aside by [SessionGuard.archivePreviousRun].
typedef SessionReport = ({
  SessionRecord record,
  int archivedAt,
  int nextRunAt,
  File log,
  File trace,
  String? osExit,
  bool? osCrashed,
  int? endedAt,
  int? androidSdk,
});

enum ExitFinding {
  crash('Crash recorded by the system or app'),
  freeze('System reported an unresponsive app'),
  lowMemory('System reclaimed memory'),
  resources('System reported resource limits'),
  memoryPressure('Possible memory pressure'),
  exception('Recent exception, exit cause uncertain'),
  unknown('Unexpected exit, cause unknown');

  const ExitFinding(this.label);
  final String label;
}

extension ExitEvidence on SessionReport {
  int get displayTime => endedAt ?? record.lastRecordedAt;

  ExitFinding get finding {
    final reason = osExit?.split(' ').first;
    if (reason == 'LOW_MEMORY') return ExitFinding.lowMemory;
    if (const {
      'ANR',
      'APP_FREEZE',
      'ABILITY_NOT_RESPONDING',
    }.contains(reason)) {
      return ExitFinding.freeze;
    }
    if (osCrashed == true ||
        const {
          'CRASH',
          'CRASH_NATIVE',
          'CPP_CRASH',
          'JS_ERROR',
          'INITIALIZATION_FAILURE',
        }.contains(reason)) {
      return ExitFinding.crash;
    }
    if (const {
      'RESOURCE_CONTROL',
      'PERFORMANCE_CONTROL',
      'EXCESSIVE_RESOURCE_USAGE',
    }.contains(reason)) {
      return ExitFinding.resources;
    }
    final recent = record.steps.where(
      (step) =>
          step.at >= displayTime - RunSnapshots.window.inMilliseconds &&
          step.at <= displayTime + 1000,
    );
    if (recent.any(
      (s) => s.name == 'memory.pressure' || s.name == 'memory.exhausted',
    )) {
      return ExitFinding.memoryPressure;
    }
    if (recent.any(
      (s) => s.name == 'dart.unhandled' || s.name == 'flutter.error',
    )) {
      return ExitFinding.exception;
    }
    return ExitFinding.unknown;
  }
}

/// Records enough about each run for the next one to tell whether it crashed,
/// and what it was doing.
///
/// A native crash takes the process down before anything can be logged, so the
/// evidence has to be on disk already: the record is rewritten at each change.
/// Every entry point is a no-op until [start] succeeds and none of them throws.
abstract final class SessionGuard {
  static const _fileName = 'session.json';

  /// A run that ends abnormally sooner than this counts as an early failure.
  static const settleAfter = Duration(seconds: 60);

  /// Clock corrections move the computed boot time a little; a real reboot
  /// moves it by at least the time the device was up.
  static const _bootTolerance = Duration(minutes: 2);

  static const _maxSteps = 40;

  static const _maxReports = 5;

  static const _logTailBytes = 256 * 1024;

  static File? _file;
  static SessionRecord? _current;
  static final _depth = <String, int>{};
  static Timer? _settleTimer;
  static _LifecycleObserver? _observer;
  static Future<void>? _archive;
  static bool _offerRecovery = false;
  static RunSnapshots? _snapshots;
  static RunSnapshots? get snapshots => _snapshots;
  static final _lastWarnings = <String, int>{};

  /// The record the previous run left, when there was a readable one.
  static SessionRecord? previous;

  static PreviousExit previousExit = PreviousExit.unknown;

  /// What the system itself said about [previous], where it says anything.
  static OsExit? previousOsExit;

  static Future<String?> Function() _osTrace = readOsExitTrace;

  /// Chosen on the recovery page: this run leaves out the work the app would
  /// otherwise start by itself.
  static bool safeMode = false;

  static SessionRecord? get current => _current;

  /// The last runs kept failing right after launch.
  static bool get offerRecovery => _offerRecovery;

  /// Judges the previous run and starts recording this one.
  ///
  /// [osExit] is the system's own account of how the previous process ended
  /// and [osTrace] its record of a crash, on the platforms that keep one.
  static Future<void> start({
    Directory? directory,
    String? version,
    int? Function() bootTime = bootTimeMillis,
    Future<OsExit?> Function() osExit = readOsExit,
    Future<String?> Function()? osTrace,
    bool observeLifecycle = true,
  }) async {
    try {
      final dir = directory ?? await getApplicationSupportDirectory();
      final appVersion = version ?? await _appVersion();
      final file = File('${dir.path}/$_fileName');
      final prev = SessionRecord.tryRead(file);
      final boot = bootTime();
      OsExit? os;
      if (prev != null) {
        try {
          os = await osExit().timeout(const Duration(seconds: 2));
        } catch (_) {
          // A failed platform query must not disable the session guard.
        }
      }
      // An exit the system recorded before the previous run began is about an
      // earlier process: this one ended unnoticed, or the app was started
      // again inside a process that never died.
      final endedAt = os?.at;
      if (prev != null &&
          endedAt != null &&
          (endedAt < prev.id - 1000 ||
              endedAt > DateTime.now().millisecondsSinceEpoch + 1000)) {
        os = null;
      }
      final exit = classify(
        prev,
        version: appVersion,
        bootAt: boot,
        osCrashed: os?.crashed,
      );
      final diagnostics = Directory('${dir.path}/diagnostics');
      try {
        await _removeExports(diagnostics);
      } catch (_) {
        // A share target may still have a file open. Retry next launch.
      }
      final samples = RunSnapshots.take(
        diagnostics,
        exit == PreviousExit.suspectedCrash ? prev?.id : null,
      );
      prev?.samples.addAll(samples);
      final record = SessionRecord(
        id: DateTime.now().millisecondsSinceEpoch,
        version: appVersion,
        bootAt: boot,
      );
      if (prev != null) _carryOver(prev, exit, record);
      _offerRecovery = record.earlyFailures >= (record.fragile ? 1 : 2);
      if (_offerRecovery) record.fragile = true;
      previous = prev;
      previousExit = exit;
      previousOsExit = os;
      _osTrace = osTrace ?? () => readOsExitTrace(expectedAt: os?.at);
      _file = file;
      _current = record;
      _snapshots = RunSnapshots(
        diagnostics,
        record.id,
        () => record.active.any((name) => name.startsWith('sync.')),
      );
      if (observeLifecycle) {
        final binding = WidgetsBinding.instance;
        _applyLifecycle(binding.lifecycleState);
        binding.addObserver(_observer = _LifecycleObserver());
      }
      step('launch');
    } catch (_) {
      _file = null;
      _current = null;
    }
  }

  static Future<String> _appVersion() async {
    try {
      return (await PackageInfo.fromPlatform()).version;
    } catch (_) {
      return 'unknown';
    }
  }

  @visibleForTesting
  static PreviousExit classify(
    SessionRecord? prev, {
    required String version,
    required int? bootAt,
    bool? osCrashed,
  }) {
    if (prev == null) return PreviousExit.unknown;
    if (prev.clean) return PreviousExit.clean;
    if (prev.version != version) return PreviousExit.appUpdated;
    // Where the system says how the process ended there is nothing to infer:
    // a crash is one even off screen, and an app the user ended is not one
    // even in mid-use.
    if (osCrashed != null) {
      return osCrashed ? PreviousExit.suspectedCrash : PreviousExit.background;
    }
    final prevBoot = prev.bootAt;
    if (prevBoot != null &&
        bootAt != null &&
        (bootAt - prevBoot).abs() > _bootTolerance.inMilliseconds) {
      return PreviousExit.deviceRestarted;
    }
    if (prev.recovery) return PreviousExit.background;
    return switch (prev.presence) {
      SessionRecord.front => PreviousExit.suspectedCrash,
      // Never reached the screen and never left it either: it died launching.
      SessionRecord.unknown when !prev.settled => PreviousExit.suspectedCrash,
      _ => PreviousExit.background,
    };
  }

  static void _carryOver(
    SessionRecord prev,
    PreviousExit exit,
    SessionRecord next,
  ) {
    // A new build starts with a clean slate.
    if (exit == PreviousExit.appUpdated) return;
    next.pendingReport = exit == PreviousExit.suspectedCrash
        ? '${prev.id}'
        : prev.pendingReport;
    // Neither says anything about whether the app itself is healthy.
    if (exit == PreviousExit.deviceRestarted || prev.recovery) {
      next.earlyFailures = prev.earlyFailures;
      next.fragile = prev.fragile;
      return;
    }
    final early = exit == PreviousExit.suspectedCrash && !prev.settled;
    next.earlyFailures = early ? prev.earlyFailures + 1 : 0;
    // An uneventful first minute outside safe mode is what clears it.
    next.fragile = prev.fragile && !(prev.settled && !prev.safeMode);
  }

  @visibleForTesting
  static String presenceOf(
    AppLifecycleState? state, {
    required bool everFront,
    required bool desktop,
  }) {
    if (state == AppLifecycleState.resumed) return SessionRecord.front;
    if (!everFront) {
      // Until the first resume the state describes the launch, not the user:
      // iOS reports inactive while starting and a desktop window stays hidden
      // until it is ready to show.
      if (state == null ||
          state == AppLifecycleState.inactive ||
          state == AppLifecycleState.detached ||
          (desktop && state == AppLifecycleState.hidden)) {
        return SessionRecord.unknown;
      }
    }
    return SessionRecord.away;
  }

  static void _applyLifecycle(AppLifecycleState? state) {
    final record = _current;
    if (record == null) return;
    if (state == AppLifecycleState.resumed) record.everFront = true;
    record.presence = presenceOf(
      state,
      everFront: record.everFront,
      desktop: App.isDesktop,
    );
  }

  @visibleForTesting
  static void onLifecycle(AppLifecycleState state) {
    final record = _current;
    if (record == null) return;
    final before = record.presence;
    _applyLifecycle(state);
    if (record.presence != before) {
      if (_settleTimer != null) {
        _snapshots?.setForeground(record.presence == SessionRecord.front);
      }
      _commit(clean: record.clean && record.presence != SessionRecord.front);
    }
  }

  /// Call once the real app is on screen.
  static void appStarted() {
    if (_current == null) return;
    _snapshots?.setForeground(_current?.presence == SessionRecord.front);
    _settleTimer ??= Timer(settleAfter, () {
      _current?.settled = true;
      _commit(clean: _current?.clean == true);
    });
  }

  static void recordError(Object error, {bool framework = false}) {
    _warning(
      error is OutOfMemoryError
          ? 'memory.exhausted'
          : framework
          ? 'flutter.error'
          : 'dart.unhandled',
    );
  }

  static void _warning(String name) {
    if (_current == null || _current!.clean) return;
    final now = DateTime.now().millisecondsSinceEpoch;
    final last = _lastWarnings[name];
    if (last != null && now >= last && now - last < 5000) return;
    _lastWarnings[name] = now;
    step(name);
    unawaited(_snapshots?.capture());
  }

  /// Notes a moment worth knowing about if this run ends badly.
  ///
  /// Each call writes the record, so keep it to occasional events and off any
  /// per-frame, per-page or per-request path.
  static void step(String name) {
    final record = _current;
    if (record == null) return;
    record.steps.add((at: DateTime.now().millisecondsSinceEpoch, name: name));
    if (record.steps.length > _maxSteps) record.steps.removeAt(0);
    _commit();
  }

  /// Marks [activity] as in progress until a matching [end]. Overlapping
  /// instances of one activity count as one.
  static void begin(String activity) {
    final record = _current;
    if (record == null) return;
    final depth = _depth[activity] = (_depth[activity] ?? 0) + 1;
    if (depth > 1) return;
    record.active.add(activity);
    step('$activity.start');
  }

  static void end(String activity) {
    final record = _current;
    final depth = _depth[activity];
    if (record == null || depth == null) return;
    if (depth > 1) {
      _depth[activity] = depth - 1;
      return;
    }
    _depth.remove(activity);
    record.active.remove(activity);
    step('$activity.end');
  }

  static Future<T> during<T>(String activity, Future<T> Function() body) async {
    begin(activity);
    try {
      return await body();
    } finally {
      end(activity);
    }
  }

  /// Call right before the app closes itself.
  static void markCleanExit() {
    if (_current == null) return;
    _snapshots?.setForeground(false);
    _commit(clean: true);
  }

  static void enterRecovery() {
    final record = _current;
    if (record == null) return;
    record.recovery = true;
    _commit();
  }

  static void leaveRecovery({required bool safe}) {
    safeMode = safe;
    final record = _current;
    if (record == null) return;
    record.recovery = false;
    record.safeMode = safe;
    // The recovery page already offered the report.
    record.pendingReport = null;
    step(safe ? 'recovery.safe' : 'recovery.normal');
  }

  /// The archived abnormal exit to tell the user about, at most once.
  static String? takePendingReport() {
    final record = _current;
    final id = record?.pendingReport;
    if (record == null || id == null) return null;
    record.pendingReport = null;
    _commit();
    return id;
  }

  static void _commit({bool clean = false}) {
    final file = _file;
    final record = _current;
    if (file == null || record == null) return;
    // Anything recorded after an exit was announced means it did not happen.
    record.clean = clean;
    record.lastAt = DateTime.now().millisecondsSinceEpoch;
    try {
      final json = jsonEncode(record.toJson());
      // No fsync: the page cache outlives a crashed process, and a write cut
      // short by power loss reads back as "nothing known".
      final tmp = File('${file.path}.tmp');
      tmp.writeAsStringSync(json);
      try {
        tmp.renameSync(file.path);
      } on FileSystemException {
        file.writeAsStringSync(json);
      }
    } catch (_) {
      // Losing a record costs a report, never the app.
    }
  }

  static Directory get _reportsDirectory =>
      Directory('${App.dataPath}/diagnostics');

  /// System share sheets may read the file after returning to the app.
  /// Keep these copies with their report until removal or the next launch.
  static Future<Directory> createExportDirectory(int? reportId) async {
    final parent = Directory(
      '${_reportsDirectory.path}/exports/${reportId ?? 'current'}',
    );
    await parent.create(recursive: true);
    return parent.createTemp();
  }

  static Future<void> _removeExports(Directory dir, [int? reportId]) async {
    final exports = Directory(
      '${dir.path}/exports${reportId == null ? '' : '/$reportId'}',
    );
    if (exports.existsSync()) await exports.delete(recursive: true);
  }

  /// Sets aside the previous run's record and the end of its log when it ended
  /// abnormally, before the next launch rotates that log away. Needs the app
  /// paths, so call it after [App.init].
  static Future<void> archivePreviousRun() =>
      _archive ??= _archivePreviousRun();

  static Future<void> _archivePreviousRun() async {
    final prev = previous;
    if (prev == null || previousExit != PreviousExit.suspectedCrash) return;
    try {
      final dir = _reportsDirectory..createSync(recursive: true);
      final os = previousOsExit;
      final redactor = Redactor();
      final archivedAt = DateTime.now().millisecondsSinceEpoch;
      final sdk = await readAndroidSdk();
      File('${dir.path}/${prev.id}.json').writeAsStringSync(
        jsonEncode({
          ...prev.toJson(),
          'archivedAt': archivedAt,
          'nextRunAt': _current?.id,
          if (os != null) 'osExit': redactor.redact(os.description),
          if (os?.crashed != null) 'osCrashed': os!.crashed,
          if (os?.at != null) 'endedAt': os!.at,
          if (sdk != null) 'androidSdk': sdk,
        }),
      );
      if (os?.crashed == true) {
        try {
          final trace = await _osTrace().timeout(const Duration(seconds: 5));
          if (trace != null) {
            await File('${dir.path}/${prev.id}.trace.txt').writeAsString(
              redactor.redact(trace.substring(0, trace.length.clamp(0, 48000))),
            );
          }
        } catch (_) {
          // Keep the app's own report when the platform trace is unavailable.
        }
      }
      // Rotate the previous log before reading it.
      Log.ensureOpen();
      final log = Log.previousFile;
      if (await log.exists()) {
        final source = await log.open();
        try {
          final length = await source.length();
          final start = length > _logTailBytes ? length - _logTailBytes : 0;
          await source.setPosition(start);
          final tail = await source.read(length - start);
          final text = await compute(_archiveErrors, (
            tail,
            prev.id,
            os?.at ?? archivedAt,
          ));
          if (text.isNotEmpty) {
            await File('${dir.path}/${prev.id}.log').writeAsString(text);
          }
        } finally {
          await source.close();
        }
      }
    } catch (e, s) {
      Log.error('Diagnostics', 'Failed to archive the previous run: $e', s);
    }
    // Housekeeping must not interfere with capturing the new evidence.
    try {
      final dir = _reportsDirectory;
      for (final id in _reportIds(dir).skip(_maxReports)) {
        try {
          await _deleteFiles(dir, id);
        } catch (_) {
          // Retry a locked attachment on a later run.
          Log.warning('Diagnostics', 'Could not remove an old report');
        }
      }
    } on FileSystemException {
      Log.warning('Diagnostics', 'Could not list old reports');
    }
  }

  /// Do not duplicate raw network, script or native logs in crash history.
  static String _archiveErrors((List<int>, int, int) input) {
    final (bytes, start, end) = input;
    final redactor = Redactor();
    final entries = Log.parse(utf8.decode(bytes, allowMalformed: true));
    final buffer = StringBuffer();
    for (final item in entries) {
      final at = item.time.millisecondsSinceEpoch;
      if (at < start - 2000 ||
          at > end ||
          item.level == LogLevel.info ||
          const {
            'JS Console',
            'Network',
            'HarmonyOS native diagnostics',
          }.contains(item.title)) {
        continue;
      }
      buffer.write(
        LogItem(
          item.level,
          redactor.redact(item.title),
          redactor.redact(item.content),
          item.time,
        ),
      );
    }
    return buffer.toString();
  }

  /// Newest first.
  static List<int> _reportIds(Directory dir) {
    if (!dir.existsSync()) return const [];
    final ids = <int>[];
    for (final entry in dir.listSync(followLinks: false)) {
      final name = entry.uri.pathSegments.last;
      if (entry is! File || !name.endsWith('.json')) continue;
      final id = int.tryParse(name.substring(0, name.length - 5));
      if (id != null) ids.add(id);
    }
    return ids..sort((a, b) => b.compareTo(a));
  }

  /// Archived abnormal exits, newest first.
  static List<SessionReport> reports() {
    final reports = <SessionReport>[];
    try {
      final dir = _reportsDirectory;
      for (final id in _reportIds(dir)) {
        try {
          final json = jsonDecode(
            File('${dir.path}/$id.json').readAsStringSync(),
          );
          if (json is! Map<String, dynamic> || json['id'] != id) continue;
          final record = SessionRecord.fromJson(json);
          final endedAt = json['endedAt'] as int?;
          DateTime.fromMillisecondsSinceEpoch(endedAt ?? record.lastRecordedAt);
          // Older archives were written after the next process had started.
          final archivedAt = json['archivedAt'] as int? ?? id;
          final next = reports.lastOrNull?.record.id ?? _current?.id;
          final bound = json['nextRunAt'] as int? ?? archivedAt;
          reports.add((
            record: record,
            archivedAt: archivedAt,
            nextRunAt: next != null && next < bound ? next : bound,
            log: File('${dir.path}/$id.log'),
            trace: File('${dir.path}/$id.trace.txt'),
            osExit: json['osExit'] as String?,
            osCrashed: json['osCrashed'] as bool?,
            endedAt: endedAt,
            androidSdk: json['androidSdk'] as int?,
          ));
        } catch (_) {
          // A damaged report must not hide the remaining ones.
        }
      }
    } catch (_) {
      // An unreadable archive is simply not offered.
    }
    return reports;
  }

  static Future<void> deleteReport(int id) async {
    await archivePreviousRun();
    await _deleteFiles(_reportsDirectory, id);
    if (_current?.pendingReport == '$id') takePendingReport();
  }

  static Future<void> _deleteFiles(Directory dir, int id) async {
    await _removeExports(dir, id);
    final all = reports();
    final index = all.indexWhere((r) => r.record.id == id);
    if (index >= 0) {
      final report = all[index];
      if (App.isOhos) {
        await deleteOhosNativeRecords(from: id, to: report.nextRunAt);
      }
      final associated = pickSystemDiagnostics(
        dir
            .listSync(followLinks: false)
            .whereType<File>()
            .map((e) => e.uri.pathSegments.last),
        from: report.record.lastRecordedAt,
        to: index > 0 ? all[index - 1].record.lastRecordedAt : null,
      );
      for (final name in associated) {
        await File('${dir.path}/$name').delete();
      }
    }
    for (final suffix in const ['log', 'trace.txt', 'json']) {
      final file = File('${dir.path}/$id.$suffix');
      if (await file.exists()) await file.delete();
    }
  }

  static Future<void> clearReports() async {
    await archivePreviousRun();
    final dir = _reportsDirectory;
    await _removeExports(dir);
    if (App.isOhos) await deleteOhosNativeRecords();
    final archived = RegExp(
      r'^(?:\d+\.(?:json|log|trace\.txt)|system-\d+-\d+\.json)$',
    );
    if (await dir.exists()) {
      await for (final entry in dir.list(followLinks: false)) {
        if (entry is File && archived.hasMatch(entry.uri.pathSegments.last)) {
          await entry.delete();
        }
      }
    }
    takePendingReport();
  }

  @visibleForTesting
  static void reset() {
    _snapshots?.dispose();
    _snapshots = null;
    _lastWarnings.clear();
    _settleTimer?.cancel();
    _settleTimer = null;
    final observer = _observer;
    if (observer != null) WidgetsBinding.instance.removeObserver(observer);
    _observer = null;
    _file = null;
    _current = null;
    _depth.clear();
    _archive = null;
    _offerRecovery = false;
    previous = null;
    previousExit = PreviousExit.unknown;
    previousOsExit = null;
    _osTrace = readOsExitTrace;
    safeMode = false;
  }
}

class _LifecycleObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() => SessionGuard._warning('memory.pressure');

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      SessionGuard.onLifecycle(state);

  @override
  Future<AppExitResponse> didRequestAppExit() async {
    SessionGuard.markCleanExit();
    return AppExitResponse.exit;
  }
}
