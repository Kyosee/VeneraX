import 'dart:async';
import 'dart:convert';
// Used by part file image_favorites.dart: computeImageFavorites runs manager
// code inside a raw guardedRead + Isolate.run (see the comment there).
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sqlite3/common.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/image_provider/image_favorites_provider.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/reading_statistics.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/utils/channel.dart';
import 'package:venera/utils/ext.dart';
import 'package:venera/utils/translations.dart';
import 'package:venera/utils/io.dart';

import 'app.dart';
import 'appdata.dart';
import 'comic_state_repository.dart';
import 'consts.dart';

part "image_favorites.dart";

typedef HistoryType = ComicType;

const historyChapterUnavailableMessage =
    'The last chapter could not be found. Your reading progress has been kept.';

abstract mixin class HistoryMixin {
  String get title;

  String? get subTitle;

  String get cover;

  String get id;

  int? get maxPage => null;

  HistoryType get historyType;
}

int _historyInt(Object? value, [int fallback = 0]) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value?.toString() ?? '') ?? fallback;
}

int? _historyNullableInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString());
}

Set<String> _readEpisodeSet(Object? value) {
  if (value is String) {
    return value.split(',').where((element) => element.isNotEmpty).toSet();
  }
  if (value is Iterable) {
    return value
        .map((element) => element?.toString() ?? '')
        .where((element) => element.isNotEmpty)
        .toSet();
  }
  return <String>{};
}

class History implements Comic {
  HistoryType type;

  DateTime time;

  @override
  String title;

  @override
  String subtitle;

  @override
  String cover;

  /// index of chapters. 1-based.
  int ep;

  /// index of pages. 1-based.
  int page;

  /// index of chapter groups. 1-based.
  /// If [group] is not null, [ep] is the index of chapter in the group.
  int? group;

  /// Source chapter identity, independent of its position in the directory.
  String? chapterId;

  @override
  String id;

  /// readEpisode is a set of episode numbers that have been read.
  /// For normal chapters, it is a set of chapter numbers.
  /// For grouped chapters, it is a set of strings in the format of "group_number-chapter_number".
  /// 1-based.
  Set<String> readEpisode;

  @override
  int? maxPage;

  History.fromModel({
    required HistoryMixin model,
    required this.ep,
    required this.page,
    this.group,
    this.chapterId,
    Set<String>? readChapters,
    DateTime? time,
  }) : type = model.historyType,
       title = model.title,
       subtitle = model.subTitle ?? '',
       cover = model.cover,
       id = model.id,
       readEpisode = readChapters ?? <String>{},
       time = time ?? DateTime.now();

  History.fromMap(Map<String, dynamic> map)
    : type = HistoryType(_historyInt(map["type"])),
      time = DateTime.fromMillisecondsSinceEpoch(_historyInt(map["time"])),
      title = map["title"]?.toString() ?? '',
      subtitle = map["subtitle"]?.toString() ?? '',
      cover = map["cover"]?.toString() ?? '',
      ep = _historyInt(map["ep"]),
      chapterId = map["chapter_id"]?.toString(),
      page = _historyInt(map["page"]),
      id = map["id"]?.toString() ?? '',
      readEpisode = _readEpisodeSet(map["readEpisode"]),
      maxPage = _historyNullableInt(map["max_page"]) {
    group = _historyNullableInt(map["chapter_group"]);
  }

  @override
  String toString() {
    return 'History{type: $type, time: $time, title: $title, subtitle: $subtitle, cover: $cover, ep: $ep, page: $page, id: $id}';
  }

  History.fromRow(Row row)
    : type = HistoryType(row["type"]),
      time = DateTime.fromMillisecondsSinceEpoch(row["time"]),
      title = row["title"],
      subtitle = row["subtitle"],
      cover = row["cover"],
      ep = row["ep"],
      page = row["page"],
      id = row["id"],
      readEpisode = Set<String>.from(
        (row["readEpisode"] as String)
            .split(',')
            .where((element) => element != ""),
      ),
      maxPage = row["max_page"],
      group = row["chapter_group"],
      chapterId = row.containsKey('chapter_id')
          ? row['chapter_id'] as String?
          : null;

  bool get hasReadingProgress => chapterId != null || ep != 0 || page != 0;

  /// Returns a 1-based flat chapter, 0 for a fresh start, or null if unresolved.
  int? resolveChapter(ComicChapters? chapters) {
    if (!hasReadingProgress) return chapters?.ids.isEmpty == true ? null : 0;
    if (chapters == null) {
      return chapterId == null && ep >= 0 && ep <= 1 && group == null ? 1 : null;
    }
    if (chapterId != null) {
      int? match;
      var index = 0;
      for (final id in chapters.ids) {
        index++;
        if (id != chapterId) continue;
        if (match != null) return null;
        match = index;
      }
      return match;
    }
    if (ep < 1) return null;
    if (chapters.isGrouped && group != null) {
      final entries = chapters.groupAt(group!);
      if (entries == null || ep > entries.length) return null;
      var flat = ep;
      for (var i = 0; i < group! - 1; i++) {
        flat += chapters.getGroupByIndex(i).length;
      }
      return flat;
    }
    return ep <= chapters.ids.length ? ep : null;
  }

  @override
  bool operator ==(Object other) {
    return other is History && type == other.type && id == other.id;
  }

  @override
  int get hashCode => Object.hash(id, type);

  @override
  String get description {
    var res = "";
    if (group != null) {
      res += "${"Group @group".tlParams({"group": group!})} - ";
    }
    if (ep >= 1) {
      res += "Chapter @ep".tlParams({"ep": ep});
    }
    if (page >= 1) {
      if (ep >= 1) {
        res += " - ";
      }
      res += "Page @page".tlParams({"page": page});
    }
    return res;
  }

  @override
  String? get favoriteId => null;

  @override
  String? get language => null;

  @override
  String get sourceKey => type == ComicType.local
      ? 'local'
      : type.comicSource?.key ?? "Unknown:${type.value}";

  @override
  double? get stars => null;

  @override
  List<String>? get tags => null;

  @override
  Map<String, dynamic> toJson() {
    throw UnimplementedError();
  }
}

class HistoryManager with ChangeNotifier {
  static HistoryManager? cache;

  HistoryManager.create();

  factory HistoryManager() =>
      cache == null ? (cache = HistoryManager.create()) : cache!;

  late CommonDatabase _db;

  late String _dbPath;

  late ReadingStatisticsStore _readingStatistics;

  bool _isCorrupted = false;

  void _handleCorruption(SqliteException e) {
    if (!_isCorrupted) {
      _isCorrupted = true;
      Log.addLog(LogLevel.error, 'History DB Corrupted', '$e');
    }
  }

  int get length {
    if (!isInitialized || _isCorrupted) return 0;
    try {
      return _db
          .select("select count(*) from history where ifnull(hidden, 0) = 0;")
          .first[0] as int;
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return 0;
    }
  }

  /// Cache of history ids. Improve the performance of find operation.
  Map<String, bool>? _cachedHistoryIds;

  /// Cache records recently modified by the app. Improve the performance of listeners.
  final cachedHistories = <String, History>{};

  bool isInitialized = false;

  Future<void> init() async {
    if (isInitialized) {
      return;
    }
    _clearCache();
    _dbPath = "${App.dataPath}/history.db";
    _db = DatabaseGateway.instance.openManaged(_dbPath);
    _ensureSchema();

    isInitialized = true;
    notifyListeners();
    ImageFavoriteManager().init();
  }

  /// Creates the history table when missing and upgrades older layouts.
  /// Idempotent; also run after [restoreFrom], whose page-level copy may bring
  /// in a backup created by an older app version.
  void _ensureSchema() {
    _db.execute("""
        create table if not exists history  (
          id text,
          title text,
          subtitle text,
          cover text,
          time int,
          type int,
          ep int,
          page int,
          readEpisode text,
          max_page int,
          chapter_group int,
          hidden int,
          chapter_id text,
          primary key (id, type)
        );
      """);

    final columns = _db.select("PRAGMA table_info(history);");
    if (!columns.any((element) => element["name"] == "chapter_group")) {
      _db.execute("alter table history add column chapter_group int;");
    }
    // `hidden` marks a record removed from the *history list* while its reading
    // state (position + read-episode marks) is kept, so clearing the list never
    // wipes a comic's read progress. Absent/NULL/0 = visible. Reading again does
    // an `insert or replace` that resets this column to NULL, un-hiding the row.
    if (!columns.any((element) => element["name"] == "hidden")) {
      _db.execute("alter table history add column hidden int;");
    }
    if (!columns.any((element) => element["name"] == "chapter_id")) {
      _db.execute("alter table history add column chapter_id text;");
    }
    if (!_hasCompositePrimaryKey(columns)) {
      _migrateToCompositePrimaryKey();
    }
    _migrateLegacyLocalType();
    _readingStatistics = ReadingStatisticsStore(_db)..ensureSchema();
  }

  /// Local comics are keyed by [ComicType.local] (0), but the details page used
  /// to derive the type from `sourceKey.hashCode`, storing their progress under
  /// a type no lookup ever asks for — the reader always reopened at page 1 and
  /// the history list showed the record as an unknown source. Move those rows
  /// onto type 0, merging into an existing record when both are present.
  void _migrateLegacyLocalType() {
    final legacyType = SourcePlatformResolver.localCanonicalKey.hashCode;
    if (legacyType == ComicType.local.value) return;
    final legacyRows = _db.select(
      "select * from history where type == ?;",
      [legacyType],
    );
    if (legacyRows.isEmpty) return;
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (final legacy in legacyRows) {
        final id = legacy["id"]?.toString() ?? '';
        if (id.isEmpty) continue;
        final current = _db.select(
          "select * from history where id == ? and type == ?;",
          [id, ComicType.local.value],
        );
        final existing = current.isEmpty ? null : current.first;
        // Newer position wins; read marks are unioned so neither side loses a
        // chapter mark. Columns are read through the tolerant helpers because
        // an imported backup may carry NULLs that History.fromRow rejects.
        final winner =
            existing != null &&
                _historyInt(existing["time"]) > _historyInt(legacy["time"])
            ? existing
            : legacy;
        final reads = <String>{
          ..._readEpisodeSet(legacy["readEpisode"]),
          if (existing != null) ..._readEpisodeSet(existing["readEpisode"]),
        };
        // A row visible on either side stays in the list.
        final visible =
            _historyInt(legacy["hidden"]) == 0 ||
            (existing != null && _historyInt(existing["hidden"]) == 0);
        _db.execute(_insertHistorySql, [
          id,
          winner["title"]?.toString() ?? '',
          winner["subtitle"]?.toString() ?? '',
          winner["cover"]?.toString() ?? '',
          _historyInt(winner["time"]),
          ComicType.local.value,
          _historyInt(winner["ep"]),
          _historyInt(winner["page"]),
          reads.join(','),
          _historyNullableInt(winner["max_page"]),
          _historyNullableInt(winner["chapter_group"]),
          winner["chapter_id"],
        ]);
        if (!visible) {
          _db.execute(
            "update history set hidden = 1 where id == ? and type == ?;",
            [id, ComicType.local.value],
          );
        }
        _db.execute("delete from history where id == ? and type == ?;", [
          id,
          legacyType,
        ]);
      }
      _db.execute('COMMIT;');
    } catch (e, s) {
      _db.execute('ROLLBACK;');
      Log.error("History", "Failed to migrate local history type: $e", s);
    }
  }

  void recordReadingDuration({
    required String id,
    required ComicType type,
    required String title,
    required String subtitle,
    required String cover,
    required DateTime startedAt,
    required Duration duration,
    bool notify = false,
  }) {
    if (!isInitialized || _isCorrupted) return;
    try {
      _readingStatistics.recordDuration(
        id: id,
        type: type,
        title: title,
        subtitle: subtitle,
        cover: cover,
        startedAt: startedAt,
        duration: duration,
      );
      if (notify) notifyListeners();
    } on SqliteException catch (e) {
      _handleCorruption(e);
    }
  }

  ReadingStatisticsSummary getReadingStatistics({
    DateTime? now,
    DateTime? month,
    DateTime? start,
    DateTime? end,
    bool allTime = false,
  }) {
    final current = now ?? DateTime.now();
    if (!isInitialized || _isCorrupted) {
      return ReadingStatisticsSummary.empty(
        current,
        month: month,
        start: start,
        end: end,
        allTime: allTime,
      );
    }
    try {
      return _readingStatistics.readSummary(
        now: current,
        month: month,
        start: start,
        end: end,
        allTime: allTime,
      );
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return ReadingStatisticsSummary.empty(
        current,
        month: month,
        start: start,
        end: end,
        allTime: allTime,
      );
    }
  }

  void clearReadingStatistics() {
    if (!isInitialized || _isCorrupted) return;
    try {
      _readingStatistics.clear();
      notifyListeners();
    } on SqliteException catch (e) {
      _handleCorruption(e);
    }
  }

  void removeReadingStatistics(String id, ComicType type) {
    if (!isInitialized || _isCorrupted) return;
    try {
      _readingStatistics.remove(id, type);
      // DataSync listens to this manager, so WebDAV receives the deletion too.
      notifyListeners();
    } on SqliteException catch (e) {
      _handleCorruption(e);
    }
  }

  /// Replaces this store's content with the database file at [sourcePath] by
  /// closing the connection, swapping the file, and reopening — see
  /// [restoreDatabaseFiles]. The dispose→replace→reopen sequence runs with no
  /// `await` in between, so no main-isolate read can observe a closed handle;
  /// background-isolate reads are held off by the surrounding exclusive window.
  Future<void> restoreFrom(String sourcePath) async {
    if (!isInitialized) {
      throw StateError("HistoryManager is not initialized; cannot restore");
    }
    _clearCache();
    DatabaseGateway.instance.closeManaged(_dbPath);
    try {
      restoreDatabaseFiles({_dbPath: sourcePath});
    } finally {
      _db = DatabaseGateway.instance.openManaged(_dbPath);
    }
    _ensureSchema();
    _isCorrupted = false;
    // image_favorites lives in this same database file: re-ensure its table
    // exists and rerun its cache-key fix against the imported rows.
    ImageFavoriteManager().init();
    updateCache();
    notifyListeners();
  }

  static const _insertHistorySql = """
        insert or replace into history (id, title, subtitle, cover, time, type, ep, page, readEpisode, max_page, chapter_group, chapter_id)
        values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
      """;

  /// Updates existing history without changing visibility or recreating a
  /// record whose reading progress has been deleted.
  static const _updateHistoryKeepVisibilitySql = """
        update history set id = ?, title = ?, subtitle = ?, cover = ?, time = ?,
        type = ?, ep = ?, page = ?, readEpisode = ?, max_page = ?, chapter_group = ?, chapter_id = ?
        where id == ? and type == ?;
      """;

  static String _cacheKey(String id, ComicType type) => "${type.value}:$id";

  bool _hasCompositePrimaryKey(ResultSet columns) {
    var idColumn = columns.firstWhereOrNull((e) => e["name"] == "id");
    var typeColumn = columns.firstWhereOrNull((e) => e["name"] == "type");
    return idColumn?["pk"] == 1 && typeColumn?["pk"] == 2;
  }

  void _migrateToCompositePrimaryKey() {
    _db.execute('BEGIN TRANSACTION;');
    try {
      _db.execute("""
        create table if not exists history_new (
          id text,
          title text,
          subtitle text,
          cover text,
          time int,
          type int,
          ep int,
          page int,
          readEpisode text,
          max_page int,
          chapter_group int,
          hidden int,
          chapter_id text,
          primary key (id, type)
        );
      """);
      _db.execute("""
          insert or replace into history_new (
            id, title, subtitle, cover, time, type, ep, page,
            readEpisode, max_page, chapter_group, hidden, chapter_id
          )
          select
            id, title, subtitle, cover, time, type, ep, page,
            readEpisode, max_page, chapter_group, hidden, chapter_id
          from history;
        """);
      _db.execute("drop table history;");
      _db.execute("alter table history_new rename to history;");
      _db.execute('COMMIT;');
    } catch (_) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  static Future<void> _addHistoryAsync(String dbPath, History newItem) {
    return DatabaseGateway.instance.isolateOp(dbPath, (db) async {
      db.execute(_insertHistorySql, _historySqlArgs(newItem));
    });
  }

  static List<Object?> _historySqlArgs(History newItem) {
    return [
      newItem.id,
      newItem.title,
      newItem.subtitle,
      newItem.cover,
      newItem.time.millisecondsSinceEpoch,
      newItem.type.value,
      newItem.ep,
      newItem.page,
      newItem.readEpisode.join(','),
      newItem.maxPage,
      newItem.group,
      newItem.chapterId,
    ];
  }

  void _writeLocalHistory(History newItem) {
    _db.execute(_insertHistorySql, _historySqlArgs(newItem));
  }

  void _mirrorToDomain(History newItem) {
    try {
      const ComicStateRepository().mirrorComic(newItem);
    } catch (_) {
      // Domain DB may not be ready; mirror is best-effort
    }
  }

  void _cacheAddedHistory(History newItem) {
    if (newItem.type == ComicType.local) _localIdsByTitle = null;
    if (_cachedHistoryIds == null) {
      updateCache();
    } else {
      _cachedHistoryIds![_cacheKey(newItem.id, newItem.type)] = true;
    }
    cachedHistories[_cacheKey(newItem.id, newItem.type)] = newItem;
    if (cachedHistories.length > 10) {
      cachedHistories.remove(cachedHistories.keys.first);
    }
  }

  void _clearCache() {
    _cachedHistoryIds = null;
    _localIdsByTitle = null;
    cachedHistories.clear();
  }

  Future<void>? _pendingHistoryWrite;

  Future<T> _queueHistoryWrite<T>(FutureOr<T> Function() action) async {
    final previous = _pendingHistoryWrite;
    final done = Completer<void>();
    _pendingHistoryWrite = done.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      if (identical(_pendingHistoryWrite, done.future)) {
        _pendingHistoryWrite = null;
      }
      done.complete();
    }
  }

  /// Create a isolate to add history to prevent blocking the UI thread.
  Future<void> addHistoryAsync(History newItem) => _queueHistoryWrite(() async {
    if (!isInitialized) return;
    await _addHistoryAsync(_dbPath, newItem);
    _mirrorToDomain(newItem);
    _cacheAddedHistory(newItem);
    notifyListeners();
  });

  /// Clears progress after earlier reader saves, retaining reading statistics.
  /// Returns the saved record for undo, independent of stale UI references.
  Future<History?> clearReadingProgress(String id, ComicType type) =>
      _queueHistoryWrite(() {
        if (!isInitialized) return null;
        final rows = _db.select(
          'select * from history where id == ? and type == ?;',
          [id, type.value],
        );
        final removed = rows.isEmpty ? null : History.fromRow(rows.first);
        remove(id, type);
        return removed;
      });

  /// add history. if exists, update time.
  ///
  /// This function would be called when user start reading.
  void addHistory(History newItem) {
    if (!isInitialized) return;
    _writeLocalHistory(newItem);
    _mirrorToDomain(newItem);
    _cacheAddedHistory(newItem);
    notifyListeners();
  }

  /// Persists [newItem] without changing whether it shows in the history list.
  ///
  /// For maintenance writes that refresh a record's display fields on the app's
  /// own initiative — resolving a missing cover, or re-attaching metadata after
  /// a local rescan. [addHistory] deliberately un-hides the row, which is right
  /// for reading but wrong here: a background cover fetch landing after the user
  /// deleted the record would bring it straight back to the list (issue #270).
  void updateHistoryKeepingVisibility(History newItem) {
    if (!isInitialized) return;
    _db.execute(_updateHistoryKeepVisibilitySql, [
      ..._historySqlArgs(newItem),
      newItem.id,
      newItem.type.value,
    ]);
    if (_db.updatedRows == 0) return;
    _mirrorToDomain(newItem);
    _cacheAddedHistory(newItem);
    notifyListeners();
  }

  Future<void> updateSourceMetadata(
    String id,
    ComicType type, {
    String? title,
    String? subtitle,
    String? cover,
  }) => _queueHistoryWrite(() {
    if (!isInitialized) return;
    final current = find(id, type);
    if (current == null) return;
    final newTitle = title ?? current.title;
    final newSubtitle = subtitle ?? current.subtitle;
    final newCover = cover ?? current.cover;
    if (current.title == newTitle &&
        current.subtitle == newSubtitle &&
        current.cover == newCover) {
      return;
    }
    _db.execute(
      'UPDATE history SET title = ?, subtitle = ?, cover = ? WHERE id = ? AND type = ?',
      [newTitle, newSubtitle, newCover, id, type.value],
    );
    current
      ..title = newTitle
      ..subtitle = newSubtitle
      ..cover = newCover;
    notifyListeners();
  });

  /// Update the set of read episodes for a comic and persist it.
  ///
  /// Used by the manual "mark as read/unread" feature on the chapters list.
  /// If no history exists yet (the user has never opened the comic), a new
  /// history record is created from [model] so the marks can still be stored.
  ///
  /// Returns the updated [History] so callers can refresh their local state.
  History updateReadEpisodes(
    HistoryMixin model,
    Set<String> readEpisode,
  ) {
    var type = model.historyType;
    var existing = find(model.id, type);
    History newItem;
    if (existing != null) {
      existing.readEpisode = readEpisode;
      // Keep the existing reading position/time untouched; only the read
      // marks change. Refresh time so the comic surfaces in recent history.
      existing.time = DateTime.now();
      newItem = existing;
    } else {
      newItem = History.fromModel(
        model: model,
        ep: 0,
        page: 0,
        readChapters: readEpisode,
      );
    }
    if (!isInitialized) return newItem;
    _writeLocalHistory(newItem);
    _mirrorToDomain(newItem);
    _cacheAddedHistory(newItem);
    notifyListeners();
    return newItem;
  }

  /// Clears the history *list* by hiding every record. Reading position and
  /// per-chapter read marks are preserved (see [hide]); a comic reappears in
  /// the list the next time it is read.
  void clearHistory() {
    if (!isInitialized) return;
    _db.execute("update history set hidden = 1 where ifnull(hidden, 0) = 0;");
    updateCache();
    notifyListeners();
  }

  void _clearLocalUnfavoritedHistory() {
    _db.execute('BEGIN TRANSACTION;');
    try {
      final idAndTypes = _db.select("""
      select id, type from history where ifnull(hidden, 0) = 0;
    """);
      for (var element in idAndTypes) {
        final id = element["id"] as String;
        final type = ComicType(element["type"] as int);
        if (!LocalFavoritesManager().isExist(id, type)) {
          _db.execute(
            """
          update history set hidden = 1
          where id == ? and type == ?;
        """,
            [id, type.value],
          );
        }
      }
      _db.execute('COMMIT;');
    } catch (e) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
  }

  /// Hides unfavorited comics from the history list, keeping their reading
  /// state (see [hide]).
  void clearUnfavoritedHistory() {
    if (!isInitialized) return;
    _clearLocalUnfavoritedHistory();
    updateCache();
    notifyListeners();
  }

  /// Hides history records older than [maxAge] from the list, counted from each
  /// record's last-read time. Reading state is preserved (see [hide]). Returns
  /// the number of rows hidden. A no-op (returns 0) when not initialized or
  /// corrupted.
  int cleanHistoryOlderThan(Duration maxAge) {
    if (!isInitialized || _isCorrupted) return 0;
    var cutoff = DateTime.now().subtract(maxAge).millisecondsSinceEpoch;
    try {
      _db.execute(
        "update history set hidden = 1 where ifnull(hidden, 0) = 0 and time < ?;",
        [cutoff],
      );
      var removed = _db.updatedRows;
      if (removed > 0) {
        updateCache();
        notifyListeners();
      }
      return removed;
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return 0;
    }
  }

  /// Removes a single comic from the history *list* by hiding it, keeping its
  /// reading position and per-chapter read marks intact so the comic's details
  /// page still shows read chapters and can resume where the user left off.
  /// Used by the history list page (single/swipe/batch delete). Reading the
  /// comic again un-hides the record.
  void hide(String id, ComicType type) {
    if (!isInitialized) return;
    _db.execute(
      """
      update history set hidden = 1
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    updateCache();
    notifyListeners();
  }

  /// Hides multiple comics from the history list, keeping their reading state
  /// (see [hide]).
  void batchHide(List<ComicID> histories) {
    if (!isInitialized || histories.isEmpty) return;
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (var history in histories) {
        _db.execute(
          """
          update history set hidden = 1
          where id == ? and type == ?;
        """,
          [history.id, history.type.value],
        );
      }
      _db.execute('COMMIT;');
    } catch (e) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    updateCache();
    notifyListeners();
  }

  /// Permanently deletes a history record, including its reading state. Use for
  /// genuine comic removal (e.g. a local comic deleted from disk), NOT for
  /// clearing the history list — use [hide] for that.
  void remove(String id, ComicType type) {
    if (!isInitialized) return;
    _db.execute(
      """
      delete from history
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    updateCache();
    notifyListeners();
  }

  void updateCache() {
    if (!isInitialized || _isCorrupted) return;
    _localIdsByTitle = null;
    try {
      _cachedHistoryIds = {};
      var res = _db.select("""
        select id, type from history;
      """);
      for (var element in res) {
        _cachedHistoryIds![_cacheKey(
              element["id"] as String,
              ComicType(element["type"] as int),
            )] =
            true;
      }
      for (var key in cachedHistories.keys.toList()) {
        if (!_cachedHistoryIds!.containsKey(key)) {
          cachedHistories.remove(key);
        }
      }
    } on SqliteException catch (e) {
      _cachedHistoryIds = {};
      _handleCorruption(e);
    }
  }

  History? find(String id, ComicType type) {
    if (!isInitialized || _isCorrupted) return null;
    final own = _findRecord(id, type);
    if (type != ComicType.local) return own;
    return _preferSyncedLocalRecord(id, own);
  }

  /// Local comic ids are per device, so reading a local comic on another
  /// device leaves its record under that device's id. Once
  /// [LocalManager.findSyncedCopy] pairs such a record with this comic, the
  /// newer of the two carries the reading state; writes go back to that
  /// record, so both devices share it (issue #348).
  History? _preferSyncedLocalRecord(String id, History? own) {
    var best = own;
    for (final otherId in syncedLocalIds(id)) {
      final other = _findRecord(otherId, ComicType.local);
      if (other != null && (best == null || other.time.isAfter(best.time))) {
        best = other;
      }
    }
    return best;
  }

  /// Ids other devices recorded this device's local comic [id] under, from
  /// the synced records [LocalManager.findSyncedCopy] pairs with it.
  List<String> syncedLocalIds(String id) {
    if (!isInitialized || _isCorrupted) return const [];
    final idsByTitle = _localRecordIdsByTitle();
    if (idsByTitle.isEmpty || !LocalManager().isInitialized) return const [];
    final LocalComic? comic;
    try {
      comic = LocalManager().find(id, ComicType.local);
    } catch (_) {
      return const [];
    }
    if (comic == null) return const [];
    return [
      for (final otherId in idsByTitle[comic.title] ?? const <String>[])
        if (otherId != id &&
            LocalManager().findSyncedCopy(otherId, comic.title)?.id == id)
          otherId,
    ];
  }

  Map<String, List<String>>? _localIdsByTitle;

  Map<String, List<String>> _localRecordIdsByTitle() {
    final cached = _localIdsByTitle;
    if (cached != null) return cached;
    final result = <String, List<String>>{};
    try {
      final rows = _db.select(
        'select id, title from history where type == ?;',
        [ComicType.local.value],
      );
      for (final row in rows) {
        final title = row['title'];
        if (title is! String || title.isEmpty) continue;
        (result[title] ??= []).add(row['id'] as String);
      }
    } on SqliteException catch (e) {
      _handleCorruption(e);
    }
    return _localIdsByTitle = result;
  }

  History? _findRecord(String id, ComicType type) {
    if (_cachedHistoryIds == null) {
      updateCache();
    }
    var key = _cacheKey(id, type);
    if (!_cachedHistoryIds!.containsKey(key)) {
      return null;
    }
    if (cachedHistories.containsKey(key)) {
      return cachedHistories[key];
    }

    try {
      var res = _db.select(
        """
      select * from history
      where id == ? and type == ?;
    """,
        [id, type.value],
      );
      if (res.isEmpty) {
        return null;
      }
      return History.fromRow(res.first);
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return null;
    }
  }

  static List<History> _queryAllHistory(CommonDatabase db) {
    // List view: hidden rows (cleared from the list but keeping their reading
    // state) are excluded. [find]/[updateCache] intentionally still see them.
    var res = db.select("""
      select * from history
      where ifnull(hidden, 0) = 0
      order by time DESC;
    """);
    return res.map((element) => History.fromRow(element)).toList();
  }

  /// Changes whenever local comics may change order by last read: a record
  /// added or removed, another one becoming the newest, or any but the newest
  /// retimed. Reading on in the newest one leaves it as it is.
  String? localReadOrderKey() {
    if (!isInitialized || _isCorrupted) return null;
    try {
      final row = _db.select(
        '''
        select count(*) as n, sum(time) - max(time) as rest,
          (select id from history where type == ?1
            order by time desc limit 1) as newest
        from history where type == ?1;
        ''',
        [ComicType.local.value],
      ).first;
      return '${row['n']}:${row['rest']}:${row['newest']}';
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return null;
    }
  }

  /// Every comic with reading state or reading time on this device, including
  /// ones cleared from the history list.
  List<ComicID> recordedComics() {
    if (!isInitialized || _isCorrupted) return const [];
    try {
      return _db
          .select('''
            select id, type from history
            union
            select id, type from reading_statistics;
          ''')
          .map(
            (row) => ComicID(ComicType(row['type'] as int), row['id'] as String),
          )
          .toList();
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return const [];
    }
  }

  List<History> getAll() {
    if (!isInitialized || _isCorrupted) return [];
    try {
      return _queryAllHistory(_db);
    } on SqliteException catch (e) {
      _handleCorruption(e);
      return [];
    }
  }

  static Future<List<History>> _getAllHistoryAsync(String dbPath) {
    // Runs in a separate isolate. Only [dbPath] (a String) is captured, never
    // `this` — the manager holds a live DB handle that can't cross isolates.
    return DatabaseGateway.instance.isolateOp(
      dbPath,
      (db) async => _queryAllHistory(db),
    );
  }

  /// Load all history in a background isolate, keeping the UI thread free when
  /// the table is large. Falls back to an empty list if not ready.
  Future<List<History>> getAllAsync() {
    if (!isInitialized || _isCorrupted) return Future.value(const []);
    return _getAllHistoryAsync(_dbPath);
  }

  /// 获取最近阅读的漫画
  List<History> getRecent() {
    if (!isInitialized) return [];
    var res = _db.select("""
      select * from history
      where ifnull(hidden, 0) = 0
      order by time DESC
      limit 20;
    """);
    return res.map((element) => History.fromRow(element)).toList();
  }

  /// 获取历史记录的数量
  int count() {
    if (!isInitialized) return 0;
    var res = _db.select("""
      select count(*) from history where ifnull(hidden, 0) = 0;
    """);
    return res.first[0] as int;
  }

  void close() {
    _clearCache();
    if (!isInitialized) return;
    isInitialized = false;
    DatabaseGateway.instance.closeManaged(_dbPath);
  }

  void batchDeleteHistories(List<ComicID> histories) {
    if (histories.isEmpty) return;
    _db.execute('BEGIN TRANSACTION;');
    try {
      for (var history in histories) {
        _db.execute(
          """
          delete from history
          where id == ? and type == ?;
        """,
          [history.id, history.type.value],
        );
      }
      _db.execute('COMMIT;');
    } catch (e) {
      _db.execute('ROLLBACK;');
      rethrow;
    }
    updateCache();
    notifyListeners();
  }

  /// Refresh history info from comic source.
  /// Fetches the latest cover, title and subtitle from the source.
  /// Keeps the reading progress (ep, page, etc.).
  Future<bool> refreshHistoryInfo(History history) async {
    if (history.sourceKey == 'local') {
      // Local comics don't need refresh
      return false;
    }

    return (await _refreshSingleHistory(history)).success;
  }

  /// Internal method to refresh a single history
  /// Retries up to 3 times on failure with 2 second delay between retries
  Future<_HistoryRefreshResult> _refreshSingleHistory(History history) async {
    var comicSource = ComicSource.find(history.sourceKey);
    if (comicSource == null || comicSource.loadComicInfo == null) {
      return const _HistoryRefreshResult(false, 'Source unavailable');
    }

    int retries = 3;
    String? lastError;
    while (true) {
      try {
        var res = await comicSource.loadComicInfo!(history.id);
        if (res.error) {
          lastError = res.errorMessage ?? 'Load failed';
          await Future.delayed(const Duration(seconds: 2));
          retries--;
          if (retries == 0) {
            return _HistoryRefreshResult(false, lastError);
          }
          continue;
        }

        var comicDetails = res.data;
        await const ComicStateRepository().updateStoredSourceMetadata(
          history.id,
          history.type,
          comicDetails,
          includeHistoryCoverAndSubtitle: true,
        );
        // Mirror full details to domain DB
        try {
          const ComicStateRepository().mirrorComicDetails(comicDetails);
        } catch (_) {}
        return const _HistoryRefreshResult(true);
      } catch (e, s) {
        lastError = e.toString();
        Log.error("History", "Exception while refreshing history info: $e\n$s");
        await Future.delayed(const Duration(seconds: 2));
        retries--;
        if (retries == 0) {
          return _HistoryRefreshResult(false, lastError);
        }
      }
    }
  }

  /// Refresh all histories from comic sources.
  /// Returns a stream with progress updates.
  /// From e0ea449c.
  Stream<RefreshProgress> refreshAllHistoriesStream({
    bool Function()? shouldCancel,
  }) {
    var controller = StreamController<RefreshProgress>();
    _refreshAllHistoriesBase(controller, shouldCancel);
    return controller.stream;
  }

  void _refreshAllHistoriesBase(
    StreamController<RefreshProgress> controller,
    bool Function()? shouldCancel,
  ) async {
    var histories = getAll();
    int total = histories.length;
    int current = 0;
    int success = 0;
    int failed = 0;
    int skipped = 0;

    controller.add(RefreshProgress(total, current, success, failed, skipped));

    var historiesToRefresh = <History>[];
    for (var history in histories) {
      if (history.sourceKey == 'local') {
        skipped++;
        current++;
        controller.add(
          RefreshProgress(total, current, success, failed, skipped),
        );
        continue;
      }
      historiesToRefresh.add(history);
    }

    total = historiesToRefresh.length;
    current = 0;
    controller.add(RefreshProgress(total, current, success, failed, skipped));

    var channel = Channel<History>(10);

    () async {
      var c = 0;
      for (var history in historiesToRefresh) {
        if (shouldCancel?.call() ?? false) {
          break;
        }
        await channel.push(history);
        c++;
        if (c % 5 == 0) {
          var delay = c % 100 + 1;
          if (delay > 10) {
            delay = 10;
          }
          await Future.delayed(Duration(seconds: delay));
        }
      }
      channel.close();
    }();

    var updateFutures = <Future>[];
    for (var i = 0; i < 5; i++) {
      var f = () async {
        while (true) {
          var history = await channel.pop();
          if (history == null) {
            break;
          }
          if (shouldCancel?.call() ?? false) {
            break;
          }
          var result = await _refreshSingleHistory(history);
          current++;
          if (result.success) {
            success++;
          } else {
            failed++;
          }
          controller.add(
            RefreshProgress(
              total,
              current,
              success,
              failed,
              skipped,
              history,
              result.errorMessage,
            ),
          );
        }
      }();
      updateFutures.add(f);
    }

    await Future.wait(updateFutures);

    notifyListeners();
    controller.close();
  }
}

class RefreshProgress {
  final int total;
  final int current;
  final int success;
  final int failed;
  final int skipped;
  final History? history;
  final String? errorMessage;

  RefreshProgress(
    this.total,
    this.current,
    this.success,
    this.failed,
    this.skipped, [
    this.history,
    this.errorMessage,
  ]);
}

class _HistoryRefreshResult {
  const _HistoryRefreshResult(this.success, [this.errorMessage]);

  final bool success;
  final String? errorMessage;
}
