import 'dart:async';
import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart' show listEquals, visibleForTesting;
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_cover_store.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_source/source_library.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/domain_database.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_performance_config.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/session_guard.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/follow_updates_scheduler.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/utils/archive.dart';
import 'package:venera/utils/ext.dart';
import 'package:zip_flutter/zip_flutter.dart';

import 'io.dart';
import 'translations.dart';

/// Coarse phases of a data import, reported to the UI for progress display.
/// The extracting phase reports bytes-written-so-far (indeterminate) by
/// polling the output directory, not a precise percentage.
enum ImportPhase { preparing, extracting, applying, reloading }

/// Progress callback for [importAppData] / [importPicaData].
/// [message] is an untranslated English key (the UI localizes it); [extractedBytes]
/// is only set during [ImportPhase.extracting].
typedef ImportProgressCallback =
    void Function(ImportPhase phase, String? message, int? extractedBytes);

/// Thrown when an import is canceled before the (uninterruptible) apply phase.
class ImportCanceledException implements Exception {
  const ImportCanceledException();
  @override
  String toString() => 'ImportCanceledException';
}
/// An import failure carrying a translation key for a user-facing message.
class ImportException implements Exception {
  final String messageKey;
  const ImportException(this.messageKey);
  @override
  String toString() => messageKey;
}

enum _BackupStore {
  history('history.db', 'Reading history'),
  favorites('local_favorite.db', 'Local Favorites'),
  readLater('read_later.db', 'Read Later'),
  cookies('cookie.db', 'Site cookies'),
  downloads('local.db', 'Local comics'),
  library('data/venera.db', 'Comic library'),
  translations('image_translation.db', 'Translation Results');

  const _BackupStore(this.entry, this.label);
  final String entry;
  final String label;

  T check<T>(T Function() operation) {
    try {
      return operation();
    } catch (e, stack) {
      _report(e, stack);
    }
  }

  Future<void> copySnapshot(String source, String target) async {
    try {
      await writeDatabaseSnapshot(source, target);
    } catch (e, stack) {
      _report(e, stack);
    }
  }

  Never _report(Object error, StackTrace stack) {
    final reason = switch (error) {
      SnapshotCheckFailure.emptyFile => 'Database file is empty',
      SnapshotCheckFailure.inconsistent => 'Database integrity check failed',
      SqliteException(extendedResultCode: 1555 || 2067) => 'Conflicting record identifiers',
      SqliteException(resultCode: 11 || 26) => 'Database is damaged or unsupported',
      SqliteException(resultCode: 13) ||
      FileSystemException(osError: OSError(errorCode: 28 || 112)) => 'Not enough storage space',
      SqliteException() || FileSystemException() => 'Database could not be read or written',
      _ => null,
    };
    Error.throwWithStackTrace(
      reason == null ? error : BackupDatabaseException._(
        this, reason, error is SqliteException ? error.extendedResultCode : null,
      ),
      stack,
    );
  }
}

/// Only archive entry names and safe reasons cross the worker isolate.
class BackupDatabaseException implements Exception {
  const BackupDatabaseException._(this._store, this._reason, [this._code]);
  final _BackupStore _store;
  final String _reason;
  final int? _code;

  String _describe(String label, String reason) =>
      '$label (${_store.entry}): $reason${_code == null ? '' : ' (SQLite $_code)'}';

  String get localizedMessage => _describe(_store.label.tl, _reason.tl);
  @override
  String toString() => _describe(_store.label, _reason);
}

/// Maps a low-level extraction/IO error to a user-facing translation key, or
/// null when it doesn't match a known category. Kept pure for unit testing.
String? importErrorMessageKey(Object error) {
  final s = error.toString().toLowerCase();
  if (s.contains('no space') ||
      s.contains('enospc') ||
      s.contains('errno = 28') ||
      s.contains('errno=28') ||
      s.contains('os error 28')) {
    return 'Not enough storage space';
  }
  if (s.contains('zip') ||
      s.contains('unzip') ||
      s.contains('corrupt') ||
      s.contains('database disk image is malformed') ||
      s.contains('file is not a database') ||
      s.contains('not a valid') ||
      s.contains('central directory') ||
      s.contains('bad archive') ||
      s.contains('failed to open') ||
      s.contains('invalid archive')) {
    return 'Backup file is corrupted or unsupported';
  }
  return null;
}

/// Isolate entry point: extracts a zip to a directory and reports the outcome
/// back over [SendPort] (null on success, the error string on failure).
void _extractIsolateEntry(List<dynamic> args) {
  final SendPort sendPort = args[0] as SendPort;
  final String src = args[1] as String;
  final String dest = args[2] as String;
  try {
    extractZip(src, dest);
    sendPort.send(null);
  } catch (e) {
    sendPort.send(e.toString());
  }
}

int _directorySizeSync(String path) {
  var total = 0;
  final dir = Directory(path);
  if (!dir.existsSync()) return 0;
  try {
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is File) {
        try {
          total += entity.lengthSync();
        } catch (_) {}
      }
    }
  } catch (_) {}
  return total;
}

/// Extracts [src] into [dest] on a background isolate, polling the output
/// directory size to report progress via [onBytes] and supporting cooperative
/// cancellation via [shouldCancel] (kills the isolate). Throws
/// [ImportCanceledException] on cancel and [ImportException] for classified
/// extraction failures.
Future<void> _extractArchiveWithProgress(
  String src,
  String dest, {
  required void Function(int bytes) onBytes,
  required bool Function() shouldCancel,
}) async {
  final resultPort = ReceivePort();
  final isolate = await Isolate.spawn(
    _extractIsolateEntry,
    [resultPort.sendPort, src, dest],
  );
  final completer = Completer<Object?>();
  late final StreamSubscription sub;
  sub = resultPort.listen((message) {
    if (!completer.isCompleted) completer.complete(message);
  });
  var canceled = false;
  final timer = Timer.periodic(const Duration(milliseconds: 500), (_) {
    if (shouldCancel()) {
      canceled = true;
      isolate.kill(priority: Isolate.immediate);
      if (!completer.isCompleted) completer.complete(null);
      return;
    }
    onBytes(_directorySizeSync(dest));
  });
  Object? result;
  try {
    result = await completer.future;
  } finally {
    timer.cancel();
    sub.cancel();
    resultPort.close();
  }
  if (canceled) {
    throw const ImportCanceledException();
  }
  if (result is String) {
    final key = importErrorMessageKey(result);
    if (key != null) throw ImportException(key);
    throw Exception(result);
  }
  onBytes(_directorySizeSync(dest));
}

int _legacyComicTypeValue(int legacyType) {
  return SourcePlatformResolver.sourceKeyFromLegacyInt(legacyType)?.hashCode ??
      legacyType;
}

Map<int, String> _loadLegacySourceTypeMap(
  Directory cacheDir,
  String? sourceTypeMapName,
) {
  if (sourceTypeMapName == null) {
    return const {};
  }
  var mapFile = cacheDir.joinFile(sourceTypeMapName);
  if (!mapFile.existsSync()) {
    return const {};
  }
  try {
    var data = jsonDecode(mapFile.readAsStringSync());
    var types = data is Map ? data['types'] : null;
    if (types is! Map) {
      return const {};
    }
    var result = <int, String>{};
    for (var entry in types.entries) {
      var typeValue = int.tryParse(entry.key.toString());
      var sourceKey = entry.value?.toString();
      if (typeValue != null && sourceKey != null) {
        result[typeValue] = sourceKey;
      }
    }
    return result;
  } catch (e, s) {
    Log.warning('Import Data', 'Failed to read legacy source type map: $e\n$s');
    return const {};
  }
}

void _rewriteLegacyTypeColumn(
  Database db,
  String table,
  String typeColumn,
  Map<int, String> typeMap,
) {
  if (typeMap.isEmpty) {
    return;
  }
  var columns = db.select('PRAGMA table_info("$table");');
  if (!columns.any((element) => element['name'] == typeColumn)) {
    return;
  }
  for (var entry in typeMap.entries) {
    if (entry.key == 0 ||
        entry.key == entry.value.hashCode ||
        entry.value == SourcePlatformResolver.localCanonicalKey) {
      continue;
    }
    db.execute(
      'UPDATE "$table" SET "$typeColumn" = ? WHERE "$typeColumn" = ?;',
      [entry.value.hashCode, entry.key],
    );
  }
}

void _rewriteLegacySourceTypes(Directory cacheDir, Map<int, String> typeMap) {
  if (typeMap.isEmpty) {
    return;
  }

  void rewrite(_BackupStore store, void Function(Database) apply) {
    final file = cacheDir.joinFile(store.entry);
    if (!file.existsSync()) return;
    store.check(() {
      final db = openRawDatabase(file.path);
      try {
        apply(db);
      } finally {
        db.dispose();
      }
    });
  }

  rewrite(_BackupStore.history, (db) => _rewriteLegacyTypeColumn(db, 'history', 'type', typeMap));
  rewrite(_BackupStore.favorites, (db) {
    final tables = db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((e) => e["name"] as String)
        .where((e) => e != "folder_order" && e != "folder_sync")
        .toList();
    for (final table in tables) {
      _rewriteLegacyTypeColumn(db, table, 'type', typeMap);
    }
  });
  rewrite(_BackupStore.downloads, (db) => _rewriteLegacyTypeColumn(db, 'comics', 'comic_type', typeMap));
  rewrite(_BackupStore.readLater, (db) => _rewriteLegacyTypeColumn(db, 'read_later', 'type', typeMap));
}

/// [includeLocalComics] controls whether the local comic library manifest
/// (local.db) is bundled. WebDAV sync passes the device-local `syncLocalComics`
/// setting so a device can opt out of pushing its manifest to the fleet (#145);
/// manual file export always includes it. [includeTranslations] does the same
/// for stored translations, following the skip-sync picker.
Future<File> exportAppData({
  bool sync = true,
  bool includeLocalComics = true,
  bool includeTranslations = true,
  bool includeCoverFiles = true,
  Map<String, dynamic>? customCovers,
}) => SessionGuard.during(
  'backup.export',
  () => _exportAppData(
    sync: sync,
    includeLocalComics: includeLocalComics,
    includeTranslations: includeTranslations,
    includeCoverFiles: includeCoverFiles,
    customCovers: customCovers,
  ),
);

Future<File> _exportAppData({
  required bool sync,
  required bool includeLocalComics,
  required bool includeTranslations,
  required bool includeCoverFiles,
  required Map<String, dynamic>? customCovers,
}) async {
  var time = DateTime.now().microsecondsSinceEpoch;
  var cacheFilePath = FilePath.join(App.cachePath, '$time.venera');
  var cacheFile = File(cacheFilePath);
  var dataPath = App.dataPath;
  if (await cacheFile.exists()) {
    await cacheFile.delete();
  }
  // Settings callbacks persist asynchronously, so an export can start while the
  // previous snapshot still contains old values. saveData serializes against an
  // in-flight write, then captures the latest in-memory settings for this backup.
  // It also recreates missing snapshots instead of letting ZIP fail opaquely.
  var appdataName = sync ? "syncdata.json" : "appdata.json";
  await appdata.saveData(false);
  if (!File(FilePath.join(dataPath, appdataName)).existsSync()) {
    throw Exception('Cannot export: failed to rebuild $appdataName');
  }
  final covers = customCovers ?? await ComicCoverStore.forExport();
  // Keep source handles alive safely while SQLite copies consistent snapshots.
  await DatabaseGateway.instance.guardedRead(() async {
  // Serialize the learned legacy-int -> source-key registry so orphan data
  // (sources that may not be installed on the importing device) can still be
  // resolved after migration. Built in the main isolate; the zip write below
  // runs in a separate isolate without access to appdata.
  Uint8List? sourceTypeMapBytes;
  final sourceTypeRegistry =
      appdata.implicitData[Appdata.sourceTypeRegistryKey];
  if (sourceTypeRegistry is Map && sourceTypeRegistry.isNotEmpty) {
    sourceTypeMapBytes = utf8.encode(
      jsonEncode({'types': sourceTypeRegistry}),
    );
  }
  var translationPrefsBytes = includeTranslations
      ? _translationPrefsBytes()
      : null;
  // Without every store ready to say what is kept, the domain database goes
  // in whole, as it always did.
  var keptComicIds = coreDataStoresReady ? _keptDomainComicIds() : null;
  final snapshotDir = Directory(FilePath.join(App.cachePath, 'export_$time'));
  await snapshotDir.create();
  var domainSnapshot = FilePath.join(snapshotDir.path, 'domain.db');
  var translationSnapshot = FilePath.join(snapshotDir.path, 'translations.db');
  String? snapshotError;
  try {
  // Snapshot copying and validation stay off the UI thread.
  snapshotError = await Isolate.run(() async {
    String? error;
    var domainFile = DomainDatabase.databasePathFor(dataPath);
    for (final store in [
      _BackupStore.history, _BackupStore.favorites, _BackupStore.readLater,
      _BackupStore.cookies, if (includeLocalComics) _BackupStore.downloads,
    ]) {
      final sourcePath = FilePath.join(dataPath, store.entry);
      if (File(sourcePath).existsSync()) {
        await store.copySnapshot(
          sourcePath, FilePath.join(snapshotDir.path, store.entry),
        );
      }
    }
    var translationStoreFile = FilePath.join(dataPath, "image_translation.db");
    final hasTranslations = includeTranslations && File(translationStoreFile).existsSync();
    if (hasTranslations) {
      _BackupStore.translations.check(() {
        TranslationStore.writeSyncSnapshot(
          sourcePath: translationStoreFile,
          targetPath: translationSnapshot,
        );
        validateDatabaseSnapshot(translationSnapshot);
      });
    }
    if (File(domainFile).existsSync()) {
      if (keptComicIds != null) {
        try {
          _BackupStore.library.check(() {
            DomainDatabase.writeSyncSnapshot(
              sourcePath: domainFile,
              targetPath: domainSnapshot,
              keptComicIds: keptComicIds,
            );
            validateDatabaseSnapshot(domainSnapshot);
          });
        } catch (e) {
          error = e.toString();
          final partial = File(domainSnapshot);
          if (partial.existsSync()) partial.deleteSync();
          await _BackupStore.library.copySnapshot(domainFile, domainSnapshot);
        }
      } else {
        await _BackupStore.library.copySnapshot(domainFile, domainSnapshot);
      }
    }
    var zipFile = ZipFile.open(cacheFilePath);
    try {
    var coverDirName = ComicCollectionStore.coverDirName;
    var historyFile = FilePath.join(snapshotDir.path, "history.db");
    var localFavoriteFile = FilePath.join(snapshotDir.path, "local_favorite.db");
    var appdataFile = FilePath.join(dataPath, appdataName);
    var cookies = FilePath.join(snapshotDir.path, "cookie.db");
    // Every entry is existence-guarded: a single missing file used to abort the
    // whole export, which for the sync path meant no device could ever upload
    // again until the file came back on its own.
    if (File(historyFile).existsSync()) {
      zipFile.addFile("history.db", historyFile);
    }
    if (File(localFavoriteFile).existsSync()) {
      zipFile.addFile("local_favorite.db", localFavoriteFile);
    }
    if (sourceTypeMapBytes != null) {
      zipFile.addFileFromBytes("source_type_map.json", sourceTypeMapBytes);
    }
    if (translationPrefsBytes != null) {
      zipFile.addFileFromBytes(
        "image_translation_prefs.json",
        translationPrefsBytes,
      );
    }
    if (hasTranslations) {
      zipFile.addFile("image_translation.db", translationSnapshot);
    }
    if (File(domainSnapshot).existsSync()) {
      zipFile.addFile("data/venera.db", domainSnapshot);
    }
    var readLaterFile = FilePath.join(snapshotDir.path, "read_later.db");
    if (File(readLaterFile).existsSync()) {
      zipFile.addFile("read_later.db", readLaterFile);
    }
    final appJson = jsonDecode(File(appdataFile).readAsStringSync()) as Map;
    final exportSettings = appJson['settings'] as Map;
    exportSettings.remove(ComicCoverStore.inheritedWebdavKey);
    ComicCoverStore.applyToSettings(exportSettings, covers);
    if (covers.containsKey(ComicCoverStore.inheritedWebdavKey)) {
      exportSettings[ComicCoverStore.inheritedWebdavKey] = covers[ComicCoverStore.inheritedWebdavKey];
    }
    zipFile.addFileFromBytes('appdata.json', utf8.encode(jsonEncode(appJson)));
    if (File(cookies).existsSync()) {
      zipFile.addFile("cookie.db", cookies);
    }
    var localDbFile = FilePath.join(snapshotDir.path, "local.db");
    if (includeLocalComics && File(localDbFile).existsSync()) {
      zipFile.addFile("local.db", localDbFile);
    }
    var sourceDir = Directory(FilePath.join(dataPath, "comic_source"));
    if (sourceDir.existsSync()) {
      for (var file in sourceDir.listSync()) {
        if (file is File && !file.name.endsWith('.tmp')) {
          zipFile.addFile("comic_source/${file.name}", file.path);
        }
      }
    }
    if (includeCoverFiles) {
      for (final name in ComicCoverStore.fileNames(covers)) {
        zipFile.addFile('$coverDirName/$name', FilePath.join(dataPath, coverDirName, name));
      }
    }
    } finally {
      zipFile.close();
    }
    return error;
  });
  } catch (_) {
    await cacheFile.deleteIgnoreError();
    rethrow;
  } finally {
    await snapshotDir.deleteIgnoreError(recursive: true);
  }
  if (snapshotError != null) {
    Log.warning('Export Data', 'Packed the whole domain database: $snapshotError');
  }
  });
  return cacheFile;
}

/// Domain comics a backup carries: every comic kept, read or timed here.
/// The rest of the domain database is this device's browsing cache.
/// Runs on the UI thread before each upload, so it reads ids only.
Set<String> _keptDomainComicIds() {
  const repository = ComicStateRepository();
  String domainId(String sourceKey, String comicId) =>
      repository.identityFor(sourceKey, comicId).comicId;
  final comics = <ComicID>{
    ..._BackupStore.history.check(HistoryManager().recordedComics),
    ..._BackupStore.favorites.check(LocalFavoritesManager().allComicIds),
    ..._BackupStore.downloads.check(LocalManager().allComicIds),
    for (final comic in _BackupStore.readLater.check(App.readLater.getAll))
      ComicID(comic.type, comic.id),
  };
  return {
    for (final comic in comics) domainId(comic.type.sourceKey, comic.id),
    for (final collection in ComicCollectionStore.all())
      for (final member in collection.members)
        domainId(member.sourceKey, member.comicId),
  };
}

/// Per-comic image-translation state (enable switch, learned language lock,
/// glossary, blocked terms). It lives in implicitData, which is NOT part of
/// appdata.json, so it is serialized out explicitly to ride the backup. Import
/// applies it back (see [_importTranslationPrefs]).
Uint8List? _translationPrefsBytes({List<(String, String)>? comics}) {
  final keys = comics?.map((comic) => '${comic.$2}@${comic.$1}').toSet();
  final prefs = <String, dynamic>{};
  for (final key in ImageTranslationService.syncedPrefKeys) {
    final value = appdata.implicitData[key];
    if (value is Map && value.isNotEmpty) {
      final filtered = keys == null
          ? value
          : {
              for (final entry in value.entries)
                if (keys.contains(entry.key)) entry.key: entry.value,
            };
      if (filtered.isNotEmpty) prefs[key] = filtered;
    }
  }
  return prefs.isEmpty ? null : utf8.encode(jsonEncode(prefs));
}

/// Marks an archive written by [exportTranslations]. Import merges such an
/// archive into the translation store and leaves everything else alone.
const translationExportMarker = 'venera_translations.json';

/// Packs every stored page translation and per-comic translation state into a
/// `.venera` archive for another device's "Import App Data". Returns null when
/// nothing is stored.
Future<File?> exportTranslations({List<(String, String)>? comics}) async {
  var store = TranslationStore();
  final selected = comics?.toSet();
  var pages = selected == null
      ? store.count
      : store.comics
          .where((comic) => selected.contains((comic.sourceKey, comic.comicId)))
          .fold<int>(0, (sum, comic) => sum + comic.pageCount);
  if (pages == 0) return null;
  var stamp = DateTime.now().microsecondsSinceEpoch;
  var workDir = Directory(
    FilePath.join(App.cachePath, 'translation_export_$stamp'),
  );
  await workDir.create(recursive: true);
  var output = File(FilePath.join(App.cachePath, 'translations_$stamp.venera'));
  try {
    var snapshot = FilePath.join(workDir.path, 'image_translation.db');
    await store.exportSnapshot(snapshot, comics: comics);
    await _zipTranslationExport(
      output.path,
      snapshot,
      utf8.encode(jsonEncode({'type': 'translations', 'version': 1, 'pages': pages})),
      _translationPrefsBytes(comics: comics),
    );
  } catch (_) {
    output.deleteIgnoreError();
    rethrow;
  } finally {
    workDir.deleteIgnoreError(recursive: true);
  }
  return output;
}

Future<void> _zipTranslationExport(
  String outputPath,
  String storePath,
  Uint8List manifest,
  Uint8List? prefs,
) {
  return Isolate.run(() {
    var zip = ZipFile.open(outputPath);
    zip.addFileFromBytes(translationExportMarker, manifest);
    zip.addFile('image_translation.db', storePath);
    if (prefs != null) {
      zip.addFileFromBytes('image_translation_prefs.json', prefs);
    }
    zip.close();
  });
}

/// Whether every SQLite-backed store the import path restores into is alive.
/// The deferred-init completer only says init *finished attempting* — after a
/// mid-init failure it still completes (so gates don't hang), which used to
/// let a startup download apply a backup over uninitialized stores (LateError
/// storms, half-applied data). Ground truth about the stores lives here.
bool get coreDataStoresReady =>
    HistoryManager().isInitialized &&
    LocalFavoritesManager().isInitialized &&
    App.readLater.isInitialized &&
    LocalManager().isInitialized &&
    App.domain.isInitialized &&
    SingleInstanceCookieJar.instance != null;

/// Returns true if [config] is a complete native WebDAV configuration:
/// a 3-element list of non-empty strings ([url, user, password]).
bool _isWebdavConfigComplete(dynamic config) {
  if (config is! List || config.length != 3) {
    return false;
  }
  if (config.whereType<String>().length != 3) {
    return false;
  }
  return config.cast<String>().every((e) => e.trim().isNotEmpty);
}

const _translationPerformanceKeys = [
  TranslationPerformanceConfig.settingKey,
  'imageTranslationPreBatchPages',
  'imageTranslationOcrWorkers',
  'imageTranslationImageConcurrency',
  'imageTranslationLlmConcurrency',
];

/// Adopts the device-local settings a picked backup carries — WebDAV account,
/// followed folders, translation performance — wherever this device has not
/// set its own. [Appdata.syncData] skips these keys and sync backups never
/// hold them; only a full export does.
Future<void> _restoreDeviceSettingsIfAbsent(Map<String, dynamic> data) async {
  final settings = data['settings'];
  if (settings is! Map) return;
  var changed = false;

  final webdav = settings['webdav'];
  if (!_isWebdavConfigComplete(appdata.settings['webdav']) &&
      _isWebdavConfigComplete(webdav)) {
    // Verbatim: the password is not trimmed.
    appdata.settings['webdav'] = (webdav as List).cast<String>().toList();
    changed = true;
  }

  var followRestored = false;
  if (!FollowUpdateScope.isConfigured) {
    final all = settings[FollowUpdateScope.allFoldersKey] == true;
    final raw = settings[FollowUpdateScope.foldersKey];
    var folders = raw is List ? raw.whereType<String>().toList() : <String>[];
    final legacy = settings[FollowUpdateScope.legacyFolderKey];
    if (!all && folders.isEmpty && legacy is String && legacy.isNotEmpty) {
      folders = [legacy];
    }
    if (all || folders.isNotEmpty) {
      appdata.settings[FollowUpdateScope.allFoldersKey] = all;
      appdata.settings[FollowUpdateScope.foldersKey] = folders;
      followRestored = changed = true;
    }
  }

  // Only the default preset counts as unset: its values come from the preset.
  final preset = settings[TranslationPerformanceConfig.settingKey];
  if (TranslationPerformanceConfig.current ==
          TranslationPerformancePreset.balanced &&
      preset is String &&
      TranslationPerformanceConfig.fromSetting(preset) !=
          TranslationPerformancePreset.balanced) {
    for (final key in _translationPerformanceKeys) {
      if (settings.containsKey(key)) appdata.settings[key] = settings[key];
    }
    changed = true;
  }

  if (changed) await appdata.saveData(false);
  if (followRestored) {
    // As the follow-updates settings dialog does for newly followed folders.
    for (final folder in FollowUpdateScope.folders()) {
      LocalFavoritesManager().prepareTableForFollowUpdates(folder, false);
    }
    unawaited(FollowUpdatesScheduler.sync());
  }
}

/// Serializes concurrent [importAppData] runs. A WebDAV download-apply and a
/// manual file import could previously run at once: both used the SAME fixed
/// `temp_data` staging dir and each deleted it wholesale on entry, yanking
/// extracted files out from under the other mid-apply.
Future<void>? _importInProgress;

/// What an [importAppData] call applied.
class ImportOutcome {
  const ImportOutcome({this.translationsOnly = false, this.translatedPages = 0});

  /// The file came from [exportTranslations]: only translations were merged.
  final bool translationsOnly;

  /// Pages stored by a translation-only import.
  final int translatedPages;
}

/// [restoreLocalComics] controls whether a bundled `local.db` is restored.
/// WebDAV download passes the device-local `syncLocalComics` setting so a
/// device opted out of manifest sync ignores the local library even in older
/// backups that still carry it (#145); manual file import always restores it.
/// [mergeTranslations] does the same for stored translations. [userRestore]
/// marks an import the user asked for (not a background sync): its translations
/// outrank deletions recorded on this device. A file from [exportTranslations]
/// is recognized and only merged, whatever the flags.
/// [restoreDeviceSettings] is for a file the user picked: the WebDAV account,
/// followed folders and translation performance it carries fill in whatever
/// this device has not set. Sync keeps those per device.
Future<ImportOutcome> importAppData(
  File file, {
  bool checkVersion = false,
  ImportProgressCallback? onProgress,
  bool Function()? shouldCancel,
  bool restoreLocalComics = true,
  bool mergeTranslations = true,
  bool userRestore = false,
  bool restoreDeviceSettings = false,
  bool requireTranslationsOnly = false,
  bool restoreCustomCovers = true,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? loadCustomCovers,
}) async {
  while (_importInProgress != null) {
    // Wait for the other import to fully finish (ignore its outcome).
    await _importInProgress!.catchError((_) {});
  }
  final completer = Completer<void>();
  _importInProgress = completer.future;
  SessionGuard.begin('backup.import');
  try {
    return await _importAppDataLocked(
      file,
      checkVersion: checkVersion,
      onProgress: onProgress,
      shouldCancel: shouldCancel,
      restoreLocalComics: restoreLocalComics,
      mergeTranslations: mergeTranslations,
      userRestore: userRestore,
      restoreDeviceSettings: restoreDeviceSettings,
      requireTranslationsOnly: requireTranslationsOnly,
      restoreCustomCovers: restoreCustomCovers,
      loadCustomCovers: loadCustomCovers,
    );
  } finally {
    SessionGuard.end('backup.import');
    _importInProgress = null;
    completer.complete();
  }
}

/// Applies an archive from [exportTranslations]: merges its pages and fills in
/// translation state this device has none of. Nothing else is touched, so it
/// is safe on a device with its own history and settings.
Future<ImportOutcome> _importTranslationPackage(
  Directory dir,
  void Function(ImportPhase phase, [String? message, int? bytes]) report,
) async {
  report(ImportPhase.applying, 'Importing translations');
  var pages = 0;
  var storeFile = dir.joinFile("image_translation.db");
  if (await storeFile.exists()) {
    // Same exclusion as the full import: a concurrent backup export must not
    // copy the file while this merge commits.
    var result = await DatabaseGateway.instance.runExclusive(
      () => ImageTranslationService.instance.mergeStoreFrom(
        storeFile.path,
        restore: true,
        adoptLocalLanguages: true,
      ),
    );
    pages = result.applied;
  }
  await _importTranslationPrefs(
    dir.joinFile("image_translation_prefs.json"),
    replace: false,
  );
  return ImportOutcome(translationsOnly: true, translatedPages: pages);
}

/// Per-comic translation preferences (enable switch / language lock / glossary
/// / blocked terms). A full restore adopts the backup's maps (newest backup
/// wins, matching the agreed policy); a translation-only import keeps this
/// device's entries and adds only comics it has none for. The service caches
/// these maps lazily, so its caches are dropped afterwards.
Future<void> _importTranslationPrefs(File file, {required bool replace}) async {
  if (!await file.exists()) return;
  try {
    var prefs = jsonDecode(await file.readAsString());
    if (prefs is! Map) return;
    for (final key in ImageTranslationService.syncedPrefKeys) {
      final incoming = prefs[key];
      if (incoming is! Map) continue;
      appdata.implicitData[key] = mergeTranslationPrefs(
        appdata.implicitData[key],
        incoming,
        replace: replace,
      );
    }
    appdata.writeImplicitData();
    ImageTranslationService.instance.reloadSyncedPrefs();
  } catch (e, s) {
    Log.warning('Import Data', 'Failed to import translation prefs: $e\n$s');
  }
}

/// One per-comic translation map after an import: the incoming map when
/// [replace], otherwise [local] with only the comics it lacks added.
@visibleForTesting
Map<dynamic, dynamic> mergeTranslationPrefs(
  Object? local,
  Map<dynamic, dynamic> incoming, {
  required bool replace,
}) {
  if (replace || local is! Map) return incoming;
  return <String, dynamic>{
    for (final e in incoming.entries) e.key.toString(): e.value,
    for (final e in local.entries) e.key.toString(): e.value,
  };
}

/// Compare source scripts and persisted accounts before restarting every source.
@visibleForTesting
Future<bool> comicSourceFilesEqual(Directory incoming, Directory live) async {
  if (!await live.exists()) return false;
  Future<Map<String, File>> files(Directory directory) async => {
    await for (final file in directory.list(followLinks: false))
      if (file is File &&
          (file.name.endsWith('.js') || file.name.endsWith('.data')))
        file.name: file,
  };
  final newFiles = await files(incoming);
  final oldFiles = await files(live);
  if (newFiles.length != oldFiles.length) return false;
  for (final entry in newFiles.entries) {
    final old = oldFiles[entry.key];
    if (old == null || await old.length() != await entry.value.length()) {
      return false;
    }
    if (!listEquals(await old.readAsBytes(), await entry.value.readAsBytes())) {
      return false;
    }
  }
  return true;
}

// Keep the isolate closure separate from import callbacks and their UI state.
Future<void> _validateIncomingDatabases(String directory, List<_BackupStore> stores) =>
    Isolate.run(() {
  for (final store in stores) {
    final path = FilePath.join(directory, store.entry);
    if (File(path).existsSync()) {
      store.check(() => validateDatabaseSnapshot(path));
    }
  }
});

Future<ImportOutcome> _importAppDataLocked(
  File file, {
  bool checkVersion = false,
  ImportProgressCallback? onProgress,
  bool Function()? shouldCancel,
  bool restoreLocalComics = true,
  bool mergeTranslations = true,
  bool userRestore = false,
  bool restoreDeviceSettings = false,
  bool requireTranslationsOnly = false,
  bool restoreCustomCovers = true,
  Future<Map<String, dynamic>> Function(Map<String, dynamic>)? loadCustomCovers,
}) async {
  void report(ImportPhase phase, [String? message, int? bytes]) {
    onProgress?.call(phase, message, bytes);
  }

  report(ImportPhase.preparing);
  // Unique staging dir per run — a leftover from a crashed run can't collide,
  // and (defense in depth) neither can a concurrent caller.
  var cacheDirPath = FilePath.join(
    App.cachePath,
    'temp_data_${DateTime.now().microsecondsSinceEpoch}',
  );
  var cacheDir = Directory(cacheDirPath);
  if (cacheDir.existsSync()) {
    cacheDir.deleteSync(recursive: true);
  }
  cacheDir.createSync();
  try {
    report(ImportPhase.extracting, null, 0);
    await _extractArchiveWithProgress(
      file.path,
      cacheDirPath,
      onBytes: (b) => report(ImportPhase.extracting, null, b),
      shouldCancel: () => shouldCancel?.call() ?? false,
    );
    if (!await cacheDir.list(recursive: true, followLinks: false).any(
      (entry) => entry is File,
    )) {
      throw const ImportException('Backup file is corrupted or unsupported');
    }
    if (cacheDir.joinFile(translationExportMarker).existsSync()) {
      await _validateIncomingDatabases(cacheDirPath, [_BackupStore.translations]);
      return await _importTranslationPackage(cacheDir, report);
    }
    if (requireTranslationsOnly) {
      throw const FormatException('Expected a translation package');
    }
    // Validate every incoming store before the first live file is replaced.
    await _validateIncomingDatabases(cacheDirPath, [
      _BackupStore.history, _BackupStore.favorites, _BackupStore.readLater,
      _BackupStore.cookies, _BackupStore.library,
      if (restoreLocalComics) _BackupStore.downloads,
      if (mergeTranslations) _BackupStore.translations,
    ]);
    var legacySourceTypeMap = _loadLegacySourceTypeMap(
      cacheDir,
      "source_type_map.json",
    );
    _rewriteLegacySourceTypes(cacheDir, legacySourceTypeMap);
    var historyFile = cacheDir.joinFile("history.db");
    var localFavoriteFile = cacheDir.joinFile("local_favorite.db");
    var domainFile = File(FilePath.join(cacheDirPath, "data", "venera.db"));
    var appdataFile = cacheDir.joinFile("appdata.json");
    var implicitDataFile = cacheDir.joinFile("implicitData.json");
    var cookieFile = cacheDir.joinFile("cookie.db");
    if (checkVersion && appdataFile.existsSync()) {
      var data = jsonDecode(await appdataFile.readAsString());
      var version = data["settings"]["dataVersion"];
      if (version is int && version <= appdata.settings["dataVersion"]) {
        return const ImportOutcome();
      }
    }
    Map<String, dynamic>? incomingData;
    if (await appdataFile.exists()) {
      incomingData = jsonDecode(await appdataFile.readAsString()) as Map<String, dynamic>;
      final settings = incomingData['settings'];
      if (settings is Map) {
        var covers = ComicCoverStore.current;
        if (restoreCustomCovers) {
          covers = ComicCoverStore.snapshot(settings);
          await ComicCoverStore.installFiles(covers, cacheDir, requireAll: false);
          if (loadCustomCovers != null) covers = await loadCustomCovers(covers);
          await ComicCoverStore.requireFiles(covers);
        }
        settings.remove(ComicCoverStore.inheritedWebdavKey);
        ComicCoverStore.applyToSettings(settings, covers);
      }
    }
    // Hold every background-isolate DB reader off while the store restores run:
    // each restore closes its connection, swaps the file, and reopens. Running
    // this inside runExclusive drains reads already dispatched to an isolate and
    // blocks new ones, so no handle is alive against a file while it is swapped.
    await DatabaseGateway.instance.runExclusive(() async {
    SourcePlatformResolver.registerLegacyIntSourceKeys(legacySourceTypeMap);
    if (await historyFile.exists()) {
      report(ImportPhase.applying, 'Importing history');
      await HistoryManager().restoreFrom(historyFile.path);
    }
    if (await localFavoriteFile.exists()) {
      report(ImportPhase.applying, 'Importing favorites');
      // The restore replaces the favorites DB wholesale, but follow-update
      // bookkeeping (has_new_update / last_update_time / last_check_time) is
      // written by THIS device's update checks and may be missing or stale in
      // the incoming backup — a startup or catch-up sync download used to
      // silently erase every unread update mark while the follow-update task
      // history kept counting them (#106). Snapshot it and merge it back in.
      var updateInfo = LocalFavoritesManager().snapshotUpdateInfo();
      await LocalFavoritesManager().restoreFrom(localFavoriteFile.path);
      LocalFavoritesManager().mergeUpdateInfo(updateInfo);
    }
    if (await domainFile.exists()) {
      report(ImportPhase.applying, 'Importing library');
      await App.domain.restoreFrom(domainFile.path);
    }
    final data = incomingData;
    if (data != null) {
      report(ImportPhase.applying, 'Importing settings');
      appdata.syncData(data);
      final settings = data['settings'];
      if (restoreCustomCovers && settings is Map && settings[ComicCoverStore.settingsKey] is Map) {
        appdata.settings[ComicCoverStore.settingsKey] = settings[ComicCoverStore.settingsKey];
        await appdata.saveData(false);
      }
      // Refresh collection-backed pages immediately after a WebDAV restore;
      // collection settings, including detail display modes, live in appdata.
      ComicCoverStore.notifyChanged();
      if (restoreDeviceSettings) {
        await _restoreDeviceSettingsIfAbsent(data);
      }
      // Which library each source installs and updates from rides along in the
      // settings. Fold a legacy single-URL library in first so the ids those
      // declarations name exist, then adopt them; otherwise this device would
      // keep handing every source to whichever library happens to sort first.
      ComicSourceLibraryManager.migrateIfNeeded();
      ComicSourceManager().adoptSyncedProvenance();
    }
    if (await implicitDataFile.exists()) {
      try {
        var implicitData = jsonDecode(await implicitDataFile.readAsString());
        if (implicitData is Map) {
          // Device-local state must survive a restore: the backup's copy of
          // these keys describes ANOTHER device. Wholesale replacement used to
          // silently flip this device's auto-sync toggle, forget its completed
          // initial sync (blocking all uploads), and clobber its sync/task
          // history. The follow-update task records are this device's own run
          // history/breakpoints too — importing a foreign copy showed another
          // device's task counts and could resume its interrupted check here.
          const deviceLocalKeys = [
            'webdavAutoSync',
            // The sync tier and the open pending-changes account are as
            // device-local as the toggle they replaced (#114): a restored
            // backup must not flip this device's cadence or forge/erase
            // its "owes an upload" state.
            'webdavSyncMode',
            'webdavPendingChanges',
            // The unconfirmed-upload record (#133) names a file THIS device
            // PUT; a restored backup must not forge or erase it.
            'webdavPendingPublish',
              Appdata.pendingCoversKey,
            'hasCompletedInitialSync',
            'webdavSetupRestorePending',
            'sync_logs',
            'data_sync_tasks',
            'follow_update_active_tasks',
            'follow_update_task_history',
            FollowUpdateScope.lastUserCancellationKey,
            'pre_translation_active_tasks',
            'pre_translation_task_history',
          ];
          final merged = Map<String, dynamic>.from(implicitData);
          for (final key in [
            ...deviceLocalKeys,
            // Kept out of sync on this device, like the store itself.
            if (!mergeTranslations) ...ImageTranslationService.syncedPrefKeys,
          ]) {
            if (appdata.implicitData.containsKey(key)) {
              merged[key] = appdata.implicitData[key];
            } else {
              merged.remove(key);
            }
          }
          appdata.implicitData
            ..clear()
            ..addAll(merged);
          appdata.writeImplicitData();
        }
      } catch (e, s) {
        Log.warning('Import Data', 'Failed to import implicit data: $e\n$s');
      }
    }
    if (await cookieFile.exists()) {
      report(ImportPhase.applying, 'Importing settings');
      var jar =
          SingleInstanceCookieJar.instance ??
          await SingleInstanceCookieJar.createInstance();
      await jar.restoreFrom(cookieFile.path);
    }
    var readLaterFile = cacheDir.joinFile("read_later.db");
    if (await readLaterFile.exists()) {
      report(ImportPhase.applying, 'Importing read later');
      await App.readLater.restoreFrom(readLaterFile.path);
    }
    var localDbFile = cacheDir.joinFile("local.db");
    if (restoreLocalComics && await localDbFile.exists()) {
      report(ImportPhase.applying, 'Importing local library');
      await LocalManager().restoreFrom(localDbFile.path);
    }
    // Finished per-page translation text. Unlike the wholesale-replaced stores
    // above, this MERGES: two devices that translated different chapters keep
    // both halves, and a page both hold keeps the newer text (see
    // [TranslationStore.mergeFrom]). No file swap, so it runs on the live
    // handle rather than close-swap-reopen.
    var translationStoreFile = cacheDir.joinFile("image_translation.db");
    if (mergeTranslations && await translationStoreFile.exists()) {
      report(ImportPhase.applying, 'Importing translations');
      await ImageTranslationService.instance.mergeStoreFrom(
        translationStoreFile.path,
        restore: userRestore,
      );
    }
    });
    // Applied AFTER the implicitData.json block above so a foreign backup
    // carrying both can't clobber these.
    if (mergeTranslations) {
      await _importTranslationPrefs(
        cacheDir.joinFile("image_translation_prefs.json"),
        replace: true,
      );
    }
    final incomingSources = Directory(FilePath.join(cacheDirPath, 'comic_source'));
    final liveDir = Directory(FilePath.join(App.dataPath, 'comic_source'));
    final sources = ComicSourceManager();
    if (await incomingSources.exists() &&
        (sources.isEmpty ||
            !await comicSourceFilesEqual(incomingSources, liveDir))) {
      report(ImportPhase.reloading);
      // Stage-then-swap. The old delete-then-copy order meant a copy failure
      // midway (disk full, locked file) permanently wiped EVERY installed
      // source together with its login/config .data. Copy into a sibling
      // staging dir first; only after all copies succeed, swap it in.
      final stagingDir = Directory(
        FilePath.join(App.dataPath, "comic_source.staging"),
      );
      if (await stagingDir.exists()) await stagingDir.delete(recursive: true);
      await stagingDir.create();
      await for (var file in incomingSources.list(followLinks: false)) {
        if (file is File) {
          if (file.name.endsWith(".js") || file.name.endsWith(".data")) {
            await file.copy(FilePath.join(stagingDir.path, file.name));
          }
        }
      }
      // Keep the final swap synchronous so callbacks cannot write between it.
      liveDir.deleteIfExistsSync(recursive: true);
      stagingDir.renameSync(liveDir.path);
      await sources.reload();
    } else {
      // Native sources capture settings even when scripts/accounts did not change.
      sources.refreshWebdavLibrarySources();
      sources.refreshCollectionSources();
      sources.reapplySourceOrder();
    }
    return const ImportOutcome();
  } finally {
    cacheDir.deleteIgnoreError(recursive: true);
  }
}

Future<void> importPicaData(
  File file, {
  ImportProgressCallback? onProgress,
  bool Function()? shouldCancel,
}) async {
  void report(ImportPhase phase, [String? message, int? bytes]) {
    onProgress?.call(phase, message, bytes);
  }

  report(ImportPhase.preparing);
  var cacheDirPath = FilePath.join(App.cachePath, 'temp_data');
  var cacheDir = Directory(cacheDirPath);
  if (cacheDir.existsSync()) {
    cacheDir.deleteSync(recursive: true);
  }
  cacheDir.createSync();
  try {
    report(ImportPhase.extracting, null, 0);
    await _extractArchiveWithProgress(
      file.path,
      cacheDirPath,
      onBytes: (b) => report(ImportPhase.extracting, null, b),
      shouldCancel: () => shouldCancel?.call() ?? false,
    );
    report(ImportPhase.applying, 'Importing favorites');
    SourcePlatformResolver.registerLegacyIntSourceKeys(
      _loadLegacySourceTypeMap(cacheDir, "source_type_map.json"),
    );
    var localFavoriteFile = cacheDir.joinFile("local_favorite.db");
    if (localFavoriteFile.existsSync()) {
      var db = openRawDatabase(localFavoriteFile.path);
      try {
        var folderNames = db
            .select("SELECT name FROM sqlite_master WHERE type='table';")
            .map((e) => e["name"] as String)
            .toList();
        folderNames.removeWhere(
          (e) => e == "folder_order" || e == "folder_sync",
        );
        for (var folderSyncValue in db.select("SELECT * FROM folder_sync;")) {
          var folderName = folderSyncValue["folder_name"];
          String sourceKey = folderSyncValue["key"];
          // 有值就跳过
          if (LocalFavoritesManager().findLinked(folderName).$1 != null) {
            continue;
          }
          try {
            LocalFavoritesManager().linkFolderToNetwork(
              folderName,
              sourceKey,
              jsonDecode(folderSyncValue["sync_data"])["folderId"],
            );
          } catch (e, stack) {
            Log.error(e.toString(), stack);
          }
        }
        for (var folderName in folderNames) {
          // A folder whose name is now reserved imports under a suffixed one.
          var target = folderName;
          if (LocalFavoritesManager.isReservedFolderName(folderName)) {
            target = LocalFavoritesManager().createFolder(folderName, true);
          } else if (!LocalFavoritesManager().existsFolder(folderName)) {
            LocalFavoritesManager().createFolder(folderName);
          }
          for (var comic in db.select("SELECT * FROM \"$folderName\";")) {
            LocalFavoritesManager().addComic(
              target,
              FavoriteItem(
                id: comic['target'],
                name: comic['name'],
                coverPath: comic['cover_path'],
                author: comic['author'],
                type: ComicType(_legacyComicTypeValue(comic['type'])),
                tags: comic['tags'].split(','),
              ),
            );
          }
        }
      } catch (e) {
        Log.error("Import Data", "Failed to import local favorite: $e");
      } finally {
        db.dispose();
      }
    }
    var historyFile = cacheDir.joinFile("history.db");
    if (historyFile.existsSync()) {
      var db = openRawDatabase(historyFile.path);
      try {
        for (var comic in db.select("SELECT * FROM history;")) {
          HistoryManager().addHistory(
            History.fromMap({
              "type": _legacyComicTypeValue(comic['type']),
              "id": comic['target'],
              "max_page": comic["max_page"],
              "ep": comic["ep"],
              "page": comic["page"],
              "time": comic["time"],
              "title": comic["title"],
              "subtitle": comic["subtitle"],
              "cover": comic["cover"],
              "readEpisode": [comic["ep"]],
            }),
          );
        }
        List<ImageFavoritesComic> imageFavoritesComicList =
            ImageFavoriteManager().comics;
        for (var comic in db.select("SELECT * FROM image_favorites;")) {
          String sourceKey = comic["id"].split("-")[0];
          if (ComicSource.find(sourceKey) == null) {
            continue;
          }
          String id = comic["id"].split("-")[1];
          int page = comic["page"];
          // 章节和page是从1开始的, pica 可能有从 0 开始的, 得转一下
          int ep = comic["ep"] == 0 ? 1 : comic["ep"];
          String title = comic["title"];
          String epName = "";
          ImageFavoritesComic? tempComic = imageFavoritesComicList
              .firstWhereOrNull((e) => e.id == id && e.sourceKey == sourceKey);
          ImageFavorite curImageFavorite = ImageFavorite(
            page,
            "",
            null,
            "",
            id,
            ep,
            sourceKey,
            epName,
          );
          if (tempComic == null) {
            tempComic = ImageFavoritesComic(
              id,
              [],
              title,
              sourceKey,
              [],
              [],
              DateTime.now(),
              "",
              {},
              "",
              1,
            );
            tempComic.imageFavoritesEp = [
              ImageFavoritesEp("", ep, [curImageFavorite], epName, 1),
            ];
            imageFavoritesComicList.add(tempComic);
          } else {
            ImageFavoritesEp? tempEp = tempComic.imageFavoritesEp
                .firstWhereOrNull((e) => e.ep == ep);
            if (tempEp == null) {
              tempComic.imageFavoritesEp.add(
                ImageFavoritesEp("", ep, [curImageFavorite], epName, 1),
              );
            } else {
              // 如果已经有这个page了, 就不添加了
              if (tempEp.imageFavorites.firstWhereOrNull(
                    (e) => e.page == page,
                  ) ==
                  null) {
                tempEp.imageFavorites.add(curImageFavorite);
              }
            }
          }
        }
        for (var temp in imageFavoritesComicList) {
          ImageFavoriteManager().addOrUpdateOrDelete(
            temp,
            temp == imageFavoritesComicList.last,
          );
        }
      } catch (e, stack) {
        Log.error("Import Data", "Failed to import history: $e", stack);
      } finally {
        db.dispose();
      }
    }
  } finally {
    cacheDir.deleteIgnoreError(recursive: true);
  }
}
