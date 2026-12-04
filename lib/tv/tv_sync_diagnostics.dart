import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/data_sync_tasks.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/utils/archive.dart';
import 'package:venera/utils/data.dart' show coreDataStoresReady;
import 'package:venera/utils/data_sync.dart';
import 'package:zip_flutter/zip_flutter.dart';

const tvSyncDiagnosticsEnabled = bool.fromEnvironment('TV_SYNC_DIAGNOSTICS');

class TvSyncDiagnosticEvent {
  TvSyncDiagnosticEvent(this.name, Map<String, num> values)
    : values = Map.unmodifiable(values),
      time = DateTime.now();

  final String name;
  final Map<String, num> values;
  final DateTime time;

  String get details =>
      values.entries.map((e) => '${e.key}=${e.value}').join('  ');

  @override
  String toString() => '${time.toIso8601String()} $name $details';
}

/// Numeric metadata only: never include credentials, paths, titles or errors.
class TvSyncDiagnostics extends ChangeNotifier {
  TvSyncDiagnostics._();

  static final instance = TvSyncDiagnostics._();
  final _events = <TvSyncDiagnosticEvent>[];
  final _taskStates = <String, String>{};
  bool _observing = false;

  List<TvSyncDiagnosticEvent> get events => List.unmodifiable(_events);
  String get report => _events.join('\n');

  void record(String name, [Map<String, num> values = const {}]) {
    if (!tvSyncDiagnosticsEnabled) return;
    final event = TvSyncDiagnosticEvent(name, values);
    _events.add(event);
    if (_events.length > 100) _events.removeAt(0);
    final line = 'TVSYNC $event';
    try {
      Log.info('TV Sync Diagnostics', line);
    } catch (_) {
      // A failed log sink must not interrupt the sync being diagnosed.
    }
    if (!kDebugMode && !Log.isMuted) debugPrint(line);
    notifyListeners();
  }

  void failure(String stage, Object error) {
    record('$stage.failed.${error.runtimeType}');
  }

  void _observeTasks() {
    if (_observing) return;
    _observing = true;
    // Imported/previous task history is not evidence of a download on this run.
    _collectTasks(recordChanges: false);
    DataSyncTaskManager.instance.addListener(_collectTasks);
  }

  void _collectTasks({bool recordChanges = true}) {
    final manager = DataSyncTaskManager.instance;
    final tasks = [...manager.currentTasks, ...manager.historyTasks];
    for (final task in tasks) {
      final phase =
          const {
            'Validating',
            'Checking',
            'Preparing',
            'Downloading',
            'Applying',
            'Uploading',
            'Cleaning',
            'Exporting',
            'Compressing',
          }.contains(task.currentPhase)
          ? task.currentPhase!
          : 'Other';
      final state = '${task.type.name}.$phase.${task.status.name}';
      if (recordChanges && _taskStates[task.id] != state) {
        record('task.$state', {
          if (task.fileName != null)
            'version': RemoteBackupInfo.fromFileName(task.fileName!).version,
          if (task.fileSize != null) 'bytes': task.fileSize!,
        });
      }
      _taskStates[task.id] = state;
    }
    _taskStates.removeWhere((id, _) => !tasks.any((t) => t.id == id));
  }

  Future<void> capture(String stage) async {
    if (!tvSyncDiagnosticsEnabled) return;
    try {
      _observeTasks();
      final sync = DataSync();
      final version = int.tryParse('${appdata.settings['dataVersion']}') ?? 0;
      record('$stage.sync', {
        'configured': sync.isConfigured ? 1 : 0,
        'version': version,
        'initialDone':
            !sync.initialRestoreDeferred &&
                (appdata.implicitData['hasCompletedInitialSync'] == true ||
                    version > 0)
            ? 1
            : 0,
        'deferred': sync.initialRestoreDeferred ? 1 : 0,
        'pending': sync.hasPendingChanges ? 1 : 0,
      });
      record('$stage.environment', {
        'storesReady': coreDataStoresReady ? 1 : 0,
        'sources': ComicSource.all().length,
        'libraries': WebdavLibraryStore.effective().length,
        'wordFilters': (appdata.settings['blockedWords'] as List).length,
        'tagFilters': (appdata.settings['blockedTags'] as List).length,
      });
      if (!coreDataStoresReady) return;
      _archive(stage);
      await Future.wait([_history(stage), _favorites(stage)]);
    } catch (e) {
      failure('$stage.inspect', e);
    }
  }

  void _archive(String stage) {
    Directory? directory;
    try {
      directory = Directory.systemTemp.createTempSync('venerax-tv-zip-');
      final path = '${directory.path}/fixture.zip';
      final bytes = Uint8List.fromList([0, 1, 127, 128, 255]);
      const name = 'probe/漫画.txt';
      final writer = ZipFile.open(path);
      try {
        writer.addFileFromBytes(name, bytes);
      } finally {
        writer.close();
      }
      final reader = ZipFile.openRead(path);
      try {
        final count = reader.entriesCount;
        record('$stage.zip.entries', {
          'pointerBits': ffi.sizeOf<ffi.IntPtr>() * 8,
          'count': count,
        });
        if (count != 1) throw const FormatException('Invalid ZIP entry count');
        final entry = reader.getEntryByName(name);
        if (entry.index != 0 || !listEquals(entry.read(), bytes)) {
          throw const FormatException('Invalid ZIP entry content');
        }
      } finally {
        reader.close();
      }
      final output = '${directory.path}/out';
      extractZip(path, output);
      if (!listEquals(File('$output/$name').readAsBytesSync(), bytes)) {
        throw const FormatException('Invalid extracted content');
      }
      record('$stage.zip.verified', {'bytes': bytes.length});
    } catch (e) {
      failure('$stage.zip', e);
    } finally {
      try {
        directory?.deleteSync(recursive: true);
      } catch (e) {
        failure('$stage.zip.cleanup', e);
      }
    }
  }

  Future<Res<bool>> restoreLatest() => DataSync().applyBackup(() async {
    await capture('restore.before');
    record('restore.start');
    try {
      final result = await DataSync().downloadData(userRestore: true);
      record(result.error ? 'restore.failed' : 'restore.finished');
      return result;
    } catch (e) {
      failure('restore', e);
      rethrow;
    } finally {
      await capture('restore.after');
    }
  });

  Future<void> _history(String stage) async {
    try {
      record('$stage.history.store', {'count': HistoryManager().length});
      final rows = await HistoryManager().getAllAsync().timeout(
        const Duration(seconds: 5),
      );
      record('$stage.history.read', {'count': rows.length});
      final visible = await TvComicEntry.resolveAll(
        rows,
      ).timeout(const Duration(seconds: 5));
      record('$stage.history.visible', {'count': visible.length});
    } catch (e) {
      failure('$stage.history', e);
    }
  }

  Future<void> _favorites(String stage) async {
    try {
      final manager = LocalFavoritesManager();
      final folders = manager.folderNames;
      record('$stage.favorites.store', {
        'folders': folders.length,
        'memberships': folders.fold<int>(
          0,
          (sum, folder) => sum + manager.count(folder),
        ),
      });
      final rows = await manager
          .getComicsInAsync(folders)
          .timeout(const Duration(seconds: 5));
      record('$stage.favorites.read', {'count': rows.length});
      final visible = await TvComicEntry.resolveAll(
        rows,
      ).timeout(const Duration(seconds: 5));
      record('$stage.favorites.visible', {'count': visible.length});
    } catch (e) {
      failure('$stage.favorites', e);
    }
  }

  Future<Res<PullSyncOutcome>> run(
    Future<Res<PullSyncOutcome>> Function() sync,
  ) async {
    await capture('before');
    record('sync.start');
    try {
      final result = await sync();
      record(result.error ? 'sync.failed' : 'sync.${result.data.name}');
      return result;
    } catch (e) {
      failure('sync', e);
      rethrow;
    } finally {
      await capture('after');
    }
  }
}
