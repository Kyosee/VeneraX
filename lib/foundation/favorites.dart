import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqlite3/common.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/follow_update_scope.dart';
import 'package:venera/foundation/image_provider/local_favorite_image.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/follow_updates_page.dart';
import 'package:venera/utils/tags_translation.dart';

import 'app.dart';
import 'comic_source/comic_source.dart';
import 'comic_state_repository.dart';
import 'comic_type.dart';
import 'chapter_follow_state.dart';
import 'favorite_folder_tree.dart';
import 'favorites_meta.dart';

export 'favorite_folder_tree.dart';

String _getTimeString(DateTime time) {
  return time.toIso8601String().replaceFirst("T", " ").substring(0, 19);
}

class FavoriteItem implements Comic {
  String name;
  String author;
  ComicType type;
  @override
  List<String> tags;
  @override
  String id;
  String coverPath;
  late String time;
  String? lastUpdateTime;
  bool? hasNewUpdate;
  int? lastCheckTime;
  int? flagUpdateTime;
  String? followState;
  int? lastUpdateEvent;

  String? get updateMarker => lastUpdateEvent?.toString();

  void copyFollowState(FavoriteItem item) {
    lastUpdateTime = item.lastUpdateTime;
    hasNewUpdate = item.hasNewUpdate;
    lastCheckTime = item.lastCheckTime;
    flagUpdateTime = item.flagUpdateTime;
    followState = item.followState;
    lastUpdateEvent = item.lastUpdateEvent;
  }

  /// Author list parsed from raw tags. Empty if unknown.
  List<String> authors;

  /// Comic serialization status (e.g. "连载中"/"完结"). Null if unknown.
  String? status;

  /// Source-provided update time string (raw, format varies by source).
  String? updateTimeMeta;

  /// Other metadata key→value (language, year, ...). Empty if none.
  Map<String, String> extraMeta;

  FavoriteItem({
    required this.id,
    required this.name,
    required this.coverPath,
    required this.author,
    required this.type,
    required this.tags,
    DateTime? favoriteTime,
    List<String>? authors,
    this.status,
    this.updateTimeMeta,
    Map<String, String>? extraMeta,
  }) : authors = authors ?? const [],
       extraMeta = extraMeta ?? const {} {
    var t = favoriteTime ?? DateTime.now();
    time = _getTimeString(t);
  }

  FavoriteItem.fromRow(Row row)
    : name = row["name"],
      author = row["author"],
      type = ComicType(row["type"]),
      tags = _parseTagsColumn(row["tags"]),
      id = row["id"],
      coverPath = row["cover_path"],
      time = row["time"],
      authors = _safeDecodeJsonList(row, "authors"),
      status = _safeReadString(row, "comic_status"),
      updateTimeMeta = _safeReadString(row, "update_time_meta"),
      extraMeta = _safeDecodeJsonMap(row, "extra_meta") {
    tags.remove("");
    lastUpdateTime = _safeReadString(row, 'last_update_time');
    hasNewUpdate = row.keys.contains('has_new_update')
        ? row['has_new_update'] == 1
        : null;
    lastCheckTime = int.tryParse(_safeReadString(row, 'last_check_time') ?? '');
    flagUpdateTime = int.tryParse(
      _safeReadString(row, 'flag_update_time') ?? '',
    );
    followState = _safeReadString(row, 'follow_state');
    lastUpdateEvent = int.tryParse(
      _safeReadString(row, 'last_update_event') ?? '',
    );
  }

  static List<String> _parseTagsColumn(Object? value) {
    if (value == null) return [];
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isEmpty) return [];
      if (trimmed.startsWith('[')) {
        return decodeJsonList(trimmed);
      }
      return trimmed.split(",").where((s) => s.isNotEmpty).toList();
    }
    return [];
  }

  static String? _safeReadString(Row row, String column) {
    try {
      final v = row[column];
      if (v == null) return null;
      final s = v.toString();
      return s.isEmpty ? null : s;
    } catch (_) {
      return null;
    }
  }

  static List<String> _safeDecodeJsonList(Row row, String column) {
    try {
      return decodeJsonList(row[column]);
    } catch (_) {
      return const [];
    }
  }

  static Map<String, String> _safeDecodeJsonMap(Row row, String column) {
    try {
      return decodeJsonMap(row[column]);
    } catch (_) {
      return const {};
    }
  }

  @override
  bool operator ==(Object other) {
    return other is FavoriteItem && other.id == id && other.type == type;
  }

  @override
  int get hashCode => id.hashCode ^ type.hashCode;

  /// Identity of a comic across folders: the store keys every folder table by
  /// (id, type), so that pair is what "the same comic" means when the
  /// follow-update scope covers several folders (#263).
  String get identityKey => '${type.value} $id';

  @override
  String toString() {
    var s = "FavoriteItem: $name $author $coverPath $hashCode $tags";
    if (s.length > 100) {
      return s.substring(0, 100);
    }
    return s;
  }

  @override
  String get cover => coverPath;

  @override
  String get description {
    var time = this.time.substring(0, 10);
    return appdata.settings['comicDisplayMode'] == 'detailed'
        ? "$time | ${type == ComicType.local ? 'local' : type.comicSource?.name ?? "Unknown"}"
        : "${type.comicSource?.name ?? "Unknown"} | $time";
  }

  @override
  String? get favoriteId => null;

  @override
  String? get language => null;

  @override
  int? get maxPage => null;

  @override
  String get sourceKey => type == ComicType.local
      ? 'local'
      : type.comicSource?.key ?? "Unknown:${type.value}";

  @override
  double? get stars => null;

  @override
  String? get subtitle => authors.isNotEmpty ? authors.join(', ') : author;

  @override
  String get title => name;

  @override
  Map<String, dynamic> toJson() {
    return {
      "name": name,
      "author": author,
      "type": type.value,
      "tags": tags,
      "id": id,
      "coverPath": coverPath,
      "sourceKey": sourceKey,
      if (authors.isNotEmpty) "authors": authors,
      if (status != null) "status": status,
      if (updateTimeMeta != null) "updateTimeMeta": updateTimeMeta,
      if (extraMeta.isNotEmpty) "extraMeta": extraMeta,
      if (lastUpdateTime != null) "lastUpdateTime": lastUpdateTime,
      if (hasNewUpdate != null) "hasNewUpdate": hasNewUpdate,
      if (lastCheckTime != null) "lastCheckTime": lastCheckTime,
      if (flagUpdateTime != null) 'flagUpdateTime': flagUpdateTime,
      if (followState != null) 'followState': followState,
      if (lastUpdateEvent != null) 'lastUpdateEvent': lastUpdateEvent,
    };
  }

  static FavoriteItem fromJson(Map<String, dynamic> json) {
    var type = json["type"] as int;
    final favorite = FavoriteItem(
      id: json["id"] ?? json['target'],
      name: json["name"],
      author: json["author"],
      coverPath: json["coverPath"],
      type: ComicType(type),
      tags: List<String>.from(json["tags"] ?? []),
      authors: json["authors"] is List
          ? List<String>.from(json["authors"])
          : null,
      status: json["status"]?.toString(),
      updateTimeMeta: json["updateTimeMeta"]?.toString(),
      extraMeta: json["extraMeta"] is Map
          ? (json["extraMeta"] as Map).map(
              (k, v) => MapEntry(k.toString(), v.toString()),
            )
          : null,
    );
    favorite.lastUpdateTime =
        json["lastUpdateTime"]?.toString() ??
        json["last_update_time"]?.toString();
    final hasNewUpdate = json["hasNewUpdate"] ?? json["has_new_update"];
    if (hasNewUpdate is bool) {
      favorite.hasNewUpdate = hasNewUpdate;
    } else if (hasNewUpdate is num) {
      favorite.hasNewUpdate = hasNewUpdate != 0;
    }
    final lastCheckTime = json["lastCheckTime"] ?? json["last_check_time"];
    if (lastCheckTime is num) {
      favorite.lastCheckTime = lastCheckTime.toInt();
    }
    favorite.flagUpdateTime = (json['flagUpdateTime'] as num?)?.toInt();
    favorite.followState = json['followState'] as String?;
    favorite.lastUpdateEvent = (json['lastUpdateEvent'] as num?)?.toInt();
    return favorite;
  }
}

class FavoriteItemWithFolderInfo extends FavoriteItem {
  String folder;

  FavoriteItemWithFolderInfo(FavoriteItem item, this.folder)
    : super(
        id: item.id,
        name: item.name,
        coverPath: item.coverPath,
        author: item.author,
        type: item.type,
        tags: item.tags,
        authors: item.authors,
        status: item.status,
        updateTimeMeta: item.updateTimeMeta,
        extraMeta: item.extraMeta,
      ) {
    copyFollowState(item);
  }
}

class FavoriteItemWithUpdateInfo extends FavoriteItem {
  String? updateTime;
  final int? lastFailedCheckTime;

  DateTime? get lastCheckDateTime => lastCheckTime == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(lastCheckTime!);

  /// Failed requests affect scheduling, but never the successful sync baseline.
  DateTime? get lastAttemptDateTime {
    final failed = lastFailedCheckTime;
    if (failed != null && (lastCheckTime == null || failed > lastCheckTime!)) {
      return DateTime.fromMillisecondsSinceEpoch(failed);
    }
    return lastCheckDateTime;
  }

  FavoriteItemWithUpdateInfo(
    FavoriteItem item,
    this.updateTime,
    bool hasNewUpdate,
    int? lastCheckTime, [
    this.lastFailedCheckTime,
  ]) : super(
         id: item.id,
         name: item.name,
         coverPath: item.coverPath,
         author: item.author,
         type: item.type,
         tags: item.tags,
         authors: item.authors,
         status: item.status,
         updateTimeMeta: item.updateTimeMeta,
         extraMeta: item.extraMeta,
       ) {
    copyFollowState(item);
    lastUpdateTime = updateTime;
    this.hasNewUpdate = hasNewUpdate;
    this.lastCheckTime = lastCheckTime;
  }

  @override
  String get description {
    var updateTime = this.updateTime ?? "Unknown";
    var sourceName = type.comicSource?.name ?? "Unknown";
    return "$updateTime | $sourceName";
  }

  @override
  operator ==(Object other) {
    return other is FavoriteItemWithUpdateInfo &&
        other.updateTime == updateTime &&
        other.hasNewUpdate == hasNewUpdate &&
        super == other;
  }

  @override
  int get hashCode =>
      super.hashCode ^ updateTime.hashCode ^ hasNewUpdate.hashCode;
}

/// Follow-update bookkeeping of one favorited comic, captured with
/// [LocalFavoritesManager.snapshotUpdateInfo] before a backup import replaces
/// the favorites database and re-applied with
/// [LocalFavoritesManager.mergeUpdateInfo] afterwards.
typedef FollowUpdateInfoRow = ({
  String id,
  int type,
  String? lastUpdateTime,
  bool hasNewUpdate,
  int? lastCheckTime,
  // Epoch ms of the last time has_new_update's value was asserted — set to 1 by
  // a check finding an update, or cleared to 0 by a read. Null for rows created
  // before this column existed. Lets the merge arbitrate the flag across devices
  // by recency instead of an OR that can never clear a read comic's mark.
  int? flagUpdateTime,
  String? followState,
  int? lastUpdateEvent,
});

/// Folder name -> rows carrying follow-update bookkeeping.
typedef FollowUpdateInfoSnapshot = Map<String, List<FollowUpdateInfoRow>>;

class LocalFavoritesManager with ChangeNotifier {
  factory LocalFavoritesManager() =>
      cache ?? (cache = LocalFavoritesManager._create());

  LocalFavoritesManager._create();

  static LocalFavoritesManager? cache;

  static const _nonFavoriteTables = {
    'folder_sync',
    'folder_order',
    'comic_links',
    'sqlite_sequence',
  };

  /// Folder nesting (child → parent). Not in [_nonFavoriteTables]: a folder
  /// some old version let the user name "folder_tree" must stay visible, so
  /// the table is told apart by its columns and nesting is turned off when the
  /// name is taken.
  static const _folderTreeTable = 'folder_tree';

  /// Names a new folder can't take.
  static bool isReservedFolderName(String name) {
    final lower = name.toLowerCase();
    return lower.startsWith('sqlite_') ||
        lower == _folderTreeTable ||
        _nonFavoriteTables.contains(lower);
  }

  late CommonDatabase _db;
  late String _dbPath;

  bool isInitialized = false;

  late Map<String, int> counts;

  bool _folderTreeUsable = false;

  /// False only when an old folder occupies the layout table's name.
  bool get supportsFolderNesting => _folderTreeUsable;

  FavoriteFolderTree? _folderTree;

  var _hashedIds = <int, int>{};

  int get totalComics {
    return _hashedIds.length;
  }

  int folderComics(String folder) {
    return counts[folder] ?? 0;
  }

  Future<void> init() async {
    counts = {};
    _folderTree = null;
    _dbPath = "${App.dataPath}/local_favorite.db";
    _db = DatabaseGateway.instance.openManaged(_dbPath);
    _ensureBookkeepingTables();
    await appdata.ensureInit();
    var folderNames = _getFolderNamesWithDB();
    for (var folder in folderNames) {
      _ensureFavoriteFolderSchema(folder);
    }
    // Make sure every followed folder carries the update columns. A folder in
    // the scope that no longer exists is simply skipped — the scope filters
    // against the live folder list on read, so nothing has to be unconfigured
    // here (which, with "all folders" on, would have no folder to point at).
    for (var folder in FollowUpdateScope.resolveFolders(
      allFolders: FollowUpdateScope.allFolders,
      selected: FollowUpdateScope.selected,
      existing: folderNames,
    )) {
      prepareTableForFollowUpdates(folder, false);
    }
    isInitialized = true;
    initCounts();
  }

  void initCounts() {
    for (var folder in folderNames) {
      counts[folder] = count(folder);
    }
    if (App.isBackgroundTask) return;
    _initHashedIds(folderNames, _dbPath).then((value) {
      _hashedIds = value;
      notifyListeners();
    });
  }

  /// Replaces this store's content with the database file at [sourcePath] by
  /// closing the connection, swapping the file, and reopening — see
  /// [restoreDatabaseFiles]. Runs inside the caller's exclusive window, so no
  /// background-isolate reader can hold the old file during the swap.
  /// Callers wanting the #106 semantics must snapshot/merge follow-update
  /// bookkeeping around this call ([snapshotUpdateInfo] / [mergeUpdateInfo]).
  ///
  /// A backup from a version without nesting has no layout table; importing
  /// it keeps this device's nesting for the folders it still has, rather than
  /// flattening every folder.
  Future<void> restoreFrom(String sourcePath) async {
    if (!isInitialized) {
      throw StateError(
        "LocalFavoritesManager is not initialized; cannot restore",
      );
    }
    final localLinks = _readFolderLinks();
    DatabaseGateway.instance.closeManaged(_dbPath);
    try {
      restoreDatabaseFiles({_dbPath: sourcePath});
    } finally {
      _db = DatabaseGateway.instance.openManaged(_dbPath);
      _folderTree = null;
    }
    final importedHasLayout = _isFolderTreeTable();
    // Re-run the schema upkeep init() performs: the imported file may come
    // from an older version or lack the bookkeeping tables entirely.
    _ensureBookkeepingTables();
    var names = _getFolderNamesWithDB();
    if (!importedHasLayout) {
      _restoreFolderLinks(localLinks, names.toSet());
    }
    for (var folder in names) {
      _ensureFavoriteFolderSchema(folder);
    }
    // A followed folder missing from the backup does NOT clear the scope: it is
    // device-local, and a foreign backup must not wipe this device's choice.
    for (var folder in FollowUpdateScope.resolveFolders(
      allFolders: FollowUpdateScope.allFolders,
      selected: FollowUpdateScope.selected,
      existing: names,
    )) {
      prepareTableForFollowUpdates(folder, false);
    }
    counts = {};
    initCounts();
    notifyListeners();
  }

  void _ensureBookkeepingTables() {
    _db.execute("""
      create table if not exists folder_order (
        folder_name text primary key,
        order_value int
      );
    """);
    _db.execute("""
      create table if not exists folder_sync (
        folder_name text primary key,
        source_key text,
        source_folder text
      );
    """);
    _db.execute("""
      create table if not exists $_folderTreeTable (
        folder_name text primary key,
        parent text
      );
    """);
    _folderTreeUsable = _isFolderTreeTable();
  }

  bool _isFolderTreeTable() =>
      _columnsOf(_db, _folderTreeTable).containsAll({'folder_name', 'parent'});

  /// Child → parent links as stored; resolving them is [FavoriteFolderTree]'s
  /// job.
  Map<String, String> _readFolderLinks() {
    if (!_folderTreeUsable) return {};
    var links = <String, String>{};
    for (var row in _db.select(
      "select folder_name, parent from $_folderTreeTable;",
    )) {
      var folder = row['folder_name'];
      var parent = row['parent'];
      if (folder is String && parent is String) {
        links[folder] = parent;
      }
    }
    return links;
  }

  /// Puts back the links whose folder and parent both survived an import.
  void _restoreFolderLinks(Map<String, String> links, Set<String> folders) {
    if (!_folderTreeUsable || links.isEmpty) return;
    _db.execute("BEGIN TRANSACTION");
    try {
      for (var e in links.entries) {
        if (folders.contains(e.key) && folders.contains(e.value)) {
          _db.execute(
            "insert or replace into $_folderTreeTable (folder_name, parent) "
            "values (?, ?);",
            [e.key, e.value],
          );
        }
      }
    } catch (e) {
      // Losing the links only flattens the folders; the import itself stands.
      Log.error("Restore Folder Layout", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
  }

  /// Rewrites folder_order as the pre-order of [children], so versions
  /// without nesting list every folder right after its parent.
  void _writeFolderOrder(Map<String?, List<String>> children) {
    final ordered = FavoriteFolderTree.flatten(children);
    for (var i = 0; i < ordered.length; i++) {
      _db.execute(
        "insert or replace into folder_order (folder_name, order_value) "
        "values (?, ?);",
        [ordered[i], i],
      );
    }
  }

  void refreshHashedIds() {
    _initHashedIds(folderNames, _dbPath).then((value) {
      _hashedIds = value;
      notifyListeners();
    });
  }

  void reduceHashedId(String id, int type) {
    var hash = id.hashCode ^ type;
    if (_hashedIds.containsKey(hash)) {
      if (_hashedIds[hash]! > 1) {
        _hashedIds[hash] = _hashedIds[hash]! - 1;
      } else {
        _hashedIds.remove(hash);
      }
    }
  }

  static Future<Map<int, int>> _initHashedIds(
    List<String> folders,
    String dbPath,
  ) {
    return DatabaseGateway.instance.isolateOp(
      dbPath,
      (db) async => _queryHashedIds(folders, db),
    );
  }

  static Map<int, int> _queryHashedIds(
    List<String> folders,
    CommonDatabase db,
  ) {
    var hashedIds = <int, int>{};
    for (var folder in folders) {
      ResultSet rows;
      try {
        rows = db.select("""
          select id, type from "$folder";
        """);
      } on SqliteException {
        // Deleted or renamed after this read was queued, possibly while it
        // runs; the refresh that change triggers covers it.
        continue;
      }
      for (var row in rows) {
        var id = row["id"] as String;
        var type = row["type"] as int;
        var hash = id.hashCode ^ type;
        hashedIds[hash] = (hashedIds[hash] ?? 0) + 1;
      }
    }
    return hashedIds;
  }

  List<String> find(String id, ComicType type) {
    if (!isInitialized) return [];
    var res = <String>[];
    for (var folder in folderNames) {
      var rows = _db.select(
        """
        select * from "$folder"
        where id == ? and type == ?;
      """,
        [id, type.value],
      );
      if (rows.isNotEmpty) {
        res.add(folder);
      }
    }
    return res;
  }

  Future<List<String>> findWithModel(FavoriteItem item) async {
    var res = <String>[];
    for (var folder in folderNames) {
      var rows = _db.select(
        """
        select * from "$folder"
        where id == ? and type == ?;
      """,
        [item.id, item.type.value],
      );
      if (rows.isNotEmpty) {
        res.add(folder);
      }
    }
    return res;
  }

  List<String> _getTablesWithDB() {
    final tables = _db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((element) => element["name"] as String)
        .toList();
    return tables;
  }

  Set<String> _tableColumns(String table) => _columnsOf(_db, table);

  bool _isFavoriteFolderTable(String table) =>
      _isFavoriteFolderTableOf(_db, table);

  void _createLocalFolderTable(String name) {
    _db.execute("""
      create table "$name"(
        id text,
        name TEXT,
        author TEXT,
        type int,
        tags TEXT,
        cover_path TEXT,
        time TEXT,
        display_order int,
        translated_tags TEXT,
        authors TEXT,
        comic_status TEXT,
        update_time_meta TEXT,
        extra_meta TEXT,
        primary key (id, type)
      );
    """);
  }

  void _insertLocalFavoriteItem(
    String folder,
    FavoriteItem comic,
    int displayOrder, [
    String? updateTime,
  ]) {
    final translatedTags = _translateTags(comic.tags);
    _db.execute(
      """
      insert or replace into "$folder" (id, name, author, type, tags, cover_path, time, translated_tags, display_order, authors, comic_status, update_time_meta, extra_meta)
      values (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);
    """,
      [
        comic.id,
        comic.name,
        comic.author,
        comic.type.value,
        jsonEncode(comic.tags),
        comic.coverPath,
        comic.time,
        translatedTags,
        displayOrder,
        encodeJsonList(comic.authors),
        comic.status,
        comic.updateTimeMeta,
        encodeJsonMap(comic.extraMeta),
      ],
    );
    final lastUpdateTime = comic.lastUpdateTime ?? updateTime;
    final hasNewUpdate = comic.hasNewUpdate;
    final lastCheckTime = comic.lastCheckTime;
    if (lastUpdateTime != null ||
        hasNewUpdate != null ||
        lastCheckTime != null ||
        comic.followState != null ||
        comic.lastUpdateEvent != null ||
        comic.flagUpdateTime != null) {
      prepareTableForFollowUpdates(folder, false);
      final updates = <String>[];
      final args = <Object?>[];
      if (lastUpdateTime != null) {
        updates.add('last_update_time = ?');
        args.add(lastUpdateTime);
      }
      if (hasNewUpdate != null) {
        updates.add('has_new_update = ?');
        args.add(hasNewUpdate ? 1 : 0);
      }
      if (lastCheckTime != null) {
        updates.add('last_check_time = ?');
        args.add(lastCheckTime);
      }
      for (final entry in {
        'follow_state': comic.followState,
        'last_update_event': comic.lastUpdateEvent,
        'flag_update_time': comic.flagUpdateTime,
      }.entries) {
        if (entry.value != null) {
          updates.add('${entry.key} = ?');
          args.add(entry.value);
        }
      }
      _db.execute(
        """
        update "$folder"
        set ${updates.join(', ')}
        where id == ? and type == ?;
      """,
        [...args, comic.id, comic.type.value],
      );
    }
    try {
      const ComicStateRepository().mirrorComic(comic);
    } catch (_) {}
  }

  void _ensureFavoriteFolderSchema(String folder) {
    var columns = _tableColumns(folder);
    // A restored task can still reference a previously followed folder.
    if (columns.contains('last_check_time') &&
        (!columns.contains('last_update_event') ||
            !columns.contains('last_failed_check_time'))) {
      _ensureUpdateColumns(_db, folder);
    }
    if (!columns.contains('type')) {
      _db.execute("""
        alter table "$folder"
        add column type int;
      """);
      _db.execute(
        """
        update "$folder"
        set type = ?
        where type is null;
      """,
        [ComicType.local.value],
      );
      columns = _tableColumns(folder);
    }
    if (!columns.contains('display_order')) {
      _db.execute("""
        alter table "$folder"
        add column display_order int;
      """);
      _db.execute("""
        update "$folder"
        set display_order = rowid
        where display_order is null;
      """);
      columns = _tableColumns(folder);
    }
    if (!columns.contains('translated_tags')) {
      _db.execute("""
        alter table "$folder"
        add column translated_tags TEXT;
      """);
      var comics = getFolderComics(folder);
      for (var comic in comics) {
        var translatedTags = _translateTags(comic.tags);
        _db.execute(
          """
            update "$folder"
            set translated_tags = ?
            where id == ? and type == ?;
          """,
          [translatedTags, comic.id, comic.type.value],
        );
      }
    }
    final hasAuthors = columns.contains('authors');
    final hasStatus = columns.contains('comic_status');
    final hasUpdateTime = columns.contains('update_time_meta');
    final hasExtra = columns.contains('extra_meta');
    if (!hasAuthors) {
      _db.execute("""
        alter table "$folder" add column authors TEXT;
      """);
    }
    if (!hasStatus) {
      _db.execute("""
        alter table "$folder" add column comic_status TEXT;
      """);
    }
    if (!hasUpdateTime) {
      _db.execute("""
        alter table "$folder" add column update_time_meta TEXT;
      """);
    }
    if (!hasExtra) {
      _db.execute("""
        alter table "$folder" add column extra_meta TEXT;
      """);
    }
    if (!hasAuthors || !hasStatus || !hasUpdateTime || !hasExtra) {
      _backfillFavoriteMetaColumns(folder);
    }
  }

  /// One-shot migration: read each row's legacy `tags` column, classify by
  /// prefix and write the buckets into the new dedicated columns. Idempotent
  /// — only run when at least one new column is missing.
  void _backfillFavoriteMetaColumns(String folder) {
    final rows = _db.select("""select id, type, tags from "$folder";""");
    for (final row in rows) {
      final raw = (row['tags'] as String?)?.split(',') ?? const <String>[];
      final buckets = splitFavoriteTags(raw);
      _db.execute(
        """
        update "$folder"
        set authors = ?, comic_status = ?, update_time_meta = ?, extra_meta = ?
        where id == ? and type == ?;
        """,
        [
          encodeJsonList(buckets.authors),
          buckets.status,
          buckets.updateTime,
          encodeJsonMap(buckets.extraMeta),
          row['id'],
          row['type'],
        ],
      );
    }
  }

  List<String> _getFolderNamesWithDB() {
    final folders = _getTablesWithDB();
    folders.removeWhere((folder) => !_isFavoriteFolderTable(folder));
    for (var folder in folders) {
      _ensureFavoriteFolderSchema(folder);
    }
    var folderToOrder = <String, int>{};
    for (var folder in folders) {
      var res = _db.select(
        """
        select * from folder_order
        where folder_name == ?;
      """,
        [folder],
      );
      if (res.isNotEmpty) {
        folderToOrder[folder] = res.first["order_value"];
      } else {
        folderToOrder[folder] = 0;
      }
    }
    folders.sort((a, b) {
      return folderToOrder[a]! - folderToOrder[b]!;
    });
    return folders;
  }

  /// Folders and their nesting, rebuilt only when the folder set or layout
  /// changes. Building it runs a schema check per folder.
  FavoriteFolderTree get folderTree {
    if (!isInitialized) return FavoriteFolderTree.empty;
    return _folderTree ??= FavoriteFolderTree.build(
      _getFolderNamesWithDB(),
      _readFolderLinks(),
    );
  }

  /// Puts [folder] under [parent] (null for the top level), as its last
  /// subfolder.
  void moveFolder(String folder, String? parent) {
    var tree = folderTree;
    if (!_folderTreeUsable) {
      throw StateError("Folder nesting is unavailable");
    }
    if (!tree.canMove(folder, parent)) {
      throw ArgumentError("Cannot move '$folder' into '$parent'");
    }
    if (tree.parentOf(folder) == parent) return;
    var children = tree.childLists();
    children[tree.parentOf(folder)]!.remove(folder);
    (children[parent] ??= []).add(folder);
    _db.execute("BEGIN TRANSACTION");
    try {
      if (parent == null) {
        _db.execute(
          "delete from $_folderTreeTable where folder_name == ?;",
          [folder],
        );
      } else {
        _db.execute(
          "insert or replace into $_folderTreeTable (folder_name, parent) "
          "values (?, ?);",
          [folder, parent],
        );
      }
      _writeFolderOrder(children);
    } catch (e) {
      _db.execute("ROLLBACK");
      rethrow;
    }
    _db.execute("COMMIT");
    _folderTree = null;
    notifyListeners();
  }

  /// Sets the order of [parent]'s subfolders (null for the top level). Names
  /// that are no longer subfolders are skipped and missing ones kept at the
  /// end, so a list read before a sync still applies.
  void reorderFolders(String? parent, List<String> order) {
    var tree = folderTree;
    var current = tree.childrenOf(parent);
    var next = [
      for (var f in order)
        if (current.contains(f)) f,
    ];
    next = {...next, ...current}.toList();
    var children = tree.childLists()..[parent] = next;
    _db.execute("BEGIN TRANSACTION");
    try {
      _writeFolderOrder(children);
    } catch (e) {
      _db.execute("ROLLBACK");
      rethrow;
    }
    _db.execute("COMMIT");
    _folderTree = null;
    notifyListeners();
  }

  int count(String folderName) {
    if (!isInitialized) return 0;
    return _db.select("""
      select count(*) as c
      from "$folderName"
    """).first["c"];
  }

  /// Every folder, each followed by its subfolders. A fresh list per call;
  /// callers may modify it.
  ///
  /// Empty while the store is down (init not run yet, or failed): reading
  /// through the `late` handle here used to throw LateInitializationError
  /// inside widget builds during degraded sessions, corrupting the element
  /// tree. Callers treat "no folders" as the safe degraded answer.
  List<String> get folderNames => [...folderTree.ordered];

  /// Folder names straight from the in-memory [counts] map, without copying
  /// a list per call as [folderNames] does — meant for paths that run per
  /// comic card or per frame (#263). Order is insertion order rather than the
  /// user's display order, so use this only where membership is what matters,
  /// not presentation.
  Iterable<String> get folderNamesCached =>
      isInitialized ? counts.keys : const <String>[];

  int maxValue(String folder) {
    return _db.select("""
        SELECT MAX(display_order) AS max_value
        FROM "$folder";
      """).firstOrNull?["max_value"] ??
        0;
  }

  int minValue(String folder) {
    return _db.select("""
        SELECT MIN(display_order) AS min_value
        FROM "$folder";
      """).firstOrNull?["min_value"] ??
        0;
  }

  List<FavoriteItem> getFolderComics(String folder) {
    var rows = _db.select("""
        select * from "$folder"
        ORDER BY display_order;
      """);
    return rows.map((element) => FavoriteItem.fromRow(element)).toList();
  }

  static Future<List<FavoriteItem>> _getFolderComicsAsync(
    String folder,
    String dbPath,
  ) {
    return DatabaseGateway.instance.isolateOp(
      dbPath,
      (db) async => _queryFolderComics(folder, db),
    );
  }

  static List<FavoriteItem> _queryFolderComics(
    String folder,
    CommonDatabase db,
  ) {
    var rows = db.select("""
      select * from "$folder"
      ORDER BY display_order;
    """);
    return rows.map((element) => FavoriteItem.fromRow(element)).toList();
  }

  /// Start a new isolate to get the comics in the folder
  Future<List<FavoriteItem>> getFolderComicsAsync(String folder) {
    return _getFolderComicsAsync(folder, _dbPath);
  }

  List<FavoriteItem> getAllComics() => getComicsIn(folderNames);

  /// Every favorited comic, without reading the rest of its row.
  List<ComicID> allComicIds() => [
    for (final folder in folderNames)
      for (final row in _db.select('select id, type from "$folder";'))
        ComicID(ComicType(row['type'] as int), row['id'] as String),
  ];

  /// Comics of [folders], each listed once.
  List<FavoriteItem> getComicsIn(List<String> folders) {
    var res = <FavoriteItem>{};
    for (final folder in folders) {
      var comics = _db.select("""
        select * from "$folder";
      """);
      res.addAll(comics.map((element) => FavoriteItem.fromRow(element)));
    }
    return res.toList();
  }

  static Future<List<FavoriteItem>> _getAllComicsAsync(
    List<String> folders,
    String dbPath,
  ) {
    return DatabaseGateway.instance.isolateOp(
      dbPath,
      (db) async => _queryAllComics(folders, db),
    );
  }

  static List<FavoriteItem> _queryAllComics(
    List<String> folders,
    CommonDatabase db,
  ) {
    var res = <FavoriteItem>{};
    for (final folder in folders) {
      ResultSet comics;
      try {
        comics = db.select("""
          select * from "$folder";
        """);
      } on SqliteException {
        // Deleted or renamed after this read was queued; failing here would
        // leave the page waiting on a load that never finishes.
        continue;
      }
      res.addAll(comics.map((element) => FavoriteItem.fromRow(element)));
    }
    return res.toList();
  }

  /// Start a new isolate to get all the comics
  Future<List<FavoriteItem>> getAllComicsAsync() =>
      getComicsInAsync(folderNames);

  Future<List<FavoriteItem>> getComicsInAsync(List<String> folders) {
    return _getAllComicsAsync(folders, _dbPath);
  }

  /// The comic shown first in [folder], used as its cover.
  FavoriteItem? firstComic(String folder) {
    if (!existsFolder(folder)) return null;
    var rows = _db.select("""
      select * from "$folder"
      order by display_order
      limit 1;
    """);
    return rows.isEmpty ? null : FavoriteItem.fromRow(rows.first);
  }

  void addTagTo(String folder, String id, String tag) {
    _db.execute('BEGIN TRANSACTION');
    try {
      final rows = _db.select(
        'select type, tags from "$folder" where id == ?;',
        [id],
      );
      for (final row in rows) {
        _db.execute(
          'update "$folder" set tags = ? where id == ? and type == ?;',
          [
            jsonEncode([tag, ...FavoriteItem._parseTagsColumn(row['tags'])]),
            id,
            row['type'],
          ],
        );
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    notifyListeners();
  }

  List<FavoriteItemWithFolderInfo> allComics() {
    var res = <FavoriteItemWithFolderInfo>[];
    for (final folder in folderNames) {
      var comics = _db.select("""
        select * from "$folder";
      """);
      res.addAll(
        comics.map(
          (element) =>
              FavoriteItemWithFolderInfo(FavoriteItem.fromRow(element), folder),
        ),
      );
    }
    return res;
  }

  bool existsFolder(String name) {
    return folderTree.contains(name);
  }

  /// create a folder
  String createFolder(String name, [bool renameWhenInvalidName = false]) {
    if (name.isEmpty) {
      if (renameWhenInvalidName) {
        int i = 0;
        while (existsFolder(i.toString())) {
          i++;
        }
        name = i.toString();
      } else {
        throw "name is empty!";
      }
    }
    if (existsFolder(name) || isReservedFolderName(name)) {
      if (renameWhenInvalidName) {
        var prevName = name;
        int i = 0;
        while (existsFolder(i.toString())) {
          i++;
        }
        name = prevName + i.toString();
      } else {
        throw Exception("Folder is existing");
      }
    }
    _createLocalFolderTable(name);
    if (_folderTreeUsable) {
      // Links left by a folder that had this name (deleted or renamed by a
      // version without nesting) must not hand the new folder a parent or
      // subfolders.
      _db.execute(
        "delete from $_folderTreeTable where folder_name == ? or parent == ?;",
        [name, name],
      );
    }
    // Appended after every existing folder; without a row the folder would
    // sort with order 0 among folders the user had arranged.
    _db.execute(
      """
      insert or replace into folder_order (folder_name, order_value)
      values (?, (select coalesce(max(order_value), -1) + 1 from folder_order));
    """,
      [name],
    );
    _folderTree = null;
    counts[name] = 0;
    notifyListeners();
    return name;
  }

  void linkFolderToNetwork(String folder, String source, String networkFolder) {
    _db.execute(
      """
      insert or replace into folder_sync (folder_name, source_key, source_folder)
      values (?, ?, ?);
    """,
      [folder, source, networkFolder],
    );
  }

  bool isLinkedToNetworkFolder(
    String folder,
    String source,
    String networkFolder,
  ) {
    var res = _db.select(
      """
      select * from folder_sync
      where folder_name == ? and source_key == ? and source_folder == ?;
    """,
      [folder, source, networkFolder],
    );
    return res.isNotEmpty;
  }

  (String?, String?) findLinked(String folder) {
    var res = _db.select(
      """
      select * from folder_sync
      where folder_name == ?;
    """,
      [folder],
    );
    if (res.isEmpty) {
      return (null, null);
    }
    return (res.first["source_key"], res.first["source_folder"]);
  }

  bool comicExists(String folder, String id, ComicType type) {
    var res = _db.select(
      """
      select * from "$folder"
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    return res.isNotEmpty;
  }

  FavoriteItem getComic(String folder, String id, ComicType type) {
    var res = _db.select(
      """
      select * from "$folder"
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (res.isEmpty) {
      throw Exception("Comic not found");
    }
    return FavoriteItem.fromRow(res.first);
  }

  String _translateTags(List<String> tags) {
    var res = <String>[];
    for (var tag in tags) {
      var translated = tag.translateTagsToCN;
      if (translated != tag) {
        res.add(translated);
      }
    }
    return res.join(",");
  }

  /// add comic to a folder.
  /// return true if success, false if already exists
  bool addComic(
    String folder,
    FavoriteItem comic, [
    int? order,
    String? updateTime,
  ]) {
    if (!existsFolder(folder)) {
      throw Exception("Folder does not exists");
    }
    var res = _db.select(
      """
      select * from "$folder"
      where id == ? and type == ?;
    """,
      [comic.id, comic.type.value],
    );
    if (res.isNotEmpty) {
      return false;
    }
    final displayOrder =
        order ??
        (appdata.settings['newFavoriteAddTo'] == "end"
            ? maxValue(folder) + 1
            : minValue(folder) - 1);
    _insertLocalFavoriteItem(folder, comic, displayOrder, updateTime);
    if (counts[folder] == null) {
      counts[folder] = count(folder);
    } else {
      counts[folder] = counts[folder]! + 1;
    }
    var hash = comic.id.hashCode ^ comic.type.value;
    _hashedIds[hash] = (_hashedIds[hash] ?? 0) + 1;
    notifyListeners();
    return true;
  }

  void _copyFollowInfo(List<String> sources, String target, FavoriteItem item) {
    final rows = <FollowUpdateInfoRow>[];
    for (final source in sources) {
      if (source == target) continue;
      _ensureUpdateColumns(_db, source);
      final row = _db.select(
        'select * from "$source" where id = ? and type = ?',
        [item.id, item.type.value],
      ).firstOrNull;
      if (row == null) continue;
      rows.add((
        id: item.id,
        type: item.type.value,
        lastUpdateTime: row['last_update_time'],
        hasNewUpdate: row['has_new_update'] == 1,
        lastCheckTime: row['last_check_time'],
        flagUpdateTime: row['flag_update_time'],
        followState: row['follow_state'],
        lastUpdateEvent: row['last_update_event'],
      ));
    }
    if (rows.isNotEmpty) _mergeFollowUpdateInfo(_db, {target: rows});
  }

  void moveFavorite(
    String sourceFolder,
    String targetFolder,
    String id,
    ComicType type,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }

    var res = _db.select(
      """
    select * from "$targetFolder"
    where id == ? and type == ?;
  """,
      [id, type.value],
    );

    if (res.isNotEmpty) {
      return;
    }

    _db.execute(
      """
      insert into "$targetFolder" (id, name, author, type, tags, cover_path, time, display_order)
      select id, name, author, type, tags, cover_path, time, ?
      from "$sourceFolder"
      where id == ? and type == ?;
    """,
      [minValue(targetFolder) - 1, id, type.value],
    );

    _copyFollowInfo(
      [sourceFolder],
      targetFolder,
      getComic(sourceFolder, id, type),
    );

    _db.execute(
      """
    delete from "$sourceFolder"
    where id == ? and type == ?;
  """,
      [id, type.value],
    );

    notifyListeners();
  }

  void batchMoveFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }

    _db.execute("BEGIN TRANSACTION");
    var displayOrder = maxValue(targetFolder) + 1;
    try {
      for (var item in items) {
        _db.execute(
          """
          insert or ignore into "$targetFolder" (id, name, author, type, tags, cover_path, time, display_order)
          select id, name, author, type, tags, cover_path, time, ?
          from "$sourceFolder"
          where id == ? and type == ?;
        """,
          [displayOrder, item.id, item.type.value],
        );

        _copyFollowInfo([sourceFolder], targetFolder, item);

        _db.execute(
          """
          delete from "$sourceFolder"
          where id == ? and type == ?;
        """,
          [item.id, item.type.value],
        );

        displayOrder++;
      }
      notifyListeners();
    } catch (e) {
      Log.error("Batch Move Favorites", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");

    // Update counts
    counts[targetFolder] = count(targetFolder);
    counts[sourceFolder] = count(sourceFolder);
    refreshHashedIds();

    notifyListeners();
  }

  void batchCopyFavorites(
    String sourceFolder,
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(sourceFolder)) {
      throw Exception("Source folder does not exist");
    }
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }

    _db.execute("BEGIN TRANSACTION");
    var displayOrder = maxValue(targetFolder) + 1;
    try {
      for (var item in items) {
        _db.execute(
          """
          insert or ignore into "$targetFolder" (id, name, author, type, tags, cover_path, time, display_order)
          select id, name, author, type, tags, cover_path, time, ?
          from "$sourceFolder"
          where id == ? and type == ?;
        """,
          [displayOrder, item.id, item.type.value],
        );

        _copyFollowInfo([sourceFolder], targetFolder, item);

        displayOrder++;
      }
      notifyListeners();
    } catch (e) {
      Log.error("Batch Copy Favorites", e.toString());
      _db.execute("ROLLBACK");
      return;
    }

    _db.execute("COMMIT");

    // Update counts
    counts[targetFolder] = count(targetFolder);
    refreshHashedIds();

    notifyListeners();
  }

  /// Copy the given items into [targetFolder] without relying on a single
  /// source folder. Used by the "All folders" aggregated view where each item
  /// may originate from a different folder. Returns the number of items that
  /// were actually added (items already present in the target are skipped).
  int batchCopyFavoritesToFolder(
    String targetFolder,
    List<FavoriteItem> items,
  ) {
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    var added = 0;
    var addedItems = <FavoriteItem>[];
    _db.execute("BEGIN TRANSACTION");
    try {
      var displayOrder = maxValue(targetFolder) + 1;
      for (var item in items) {
        var exists = _db.select(
          """
          select 1 from "$targetFolder"
          where id == ? and type == ?;
        """,
          [item.id, item.type.value],
        );
        if (exists.isNotEmpty) {
          continue;
        }
        _insertLocalFavoriteItem(targetFolder, item, displayOrder);
        _copyFollowInfo(folderNames, targetFolder, item);
        displayOrder++;
        added++;
        addedItems.add(item);
      }
    } catch (e) {
      Log.error("Batch Copy Favorites To Folder", e.toString());
      _db.execute("ROLLBACK");
      return 0;
    }
    _db.execute("COMMIT");
    counts[targetFolder] = count(targetFolder);
    refreshHashedIds();
    if (addedItems.isNotEmpty) {}
    notifyListeners();
    return added;
  }

  /// Move the given items into [targetFolder] from wherever they currently
  /// live. Used by the aggregated views: each item is inserted into
  /// [targetFolder] and then removed from every other folder, or only from
  /// [fromFolders] when given (a folder viewed with its subfolders).
  void batchMoveFavoritesToFolder(
    String targetFolder,
    List<FavoriteItem> items, {
    List<String>? fromFolders,
  }) {
    if (!existsFolder(targetFolder)) {
      throw Exception("Target folder does not exist");
    }
    _db.execute("BEGIN TRANSACTION");
    try {
      var allFolders = fromFolders?.where(existsFolder).toList() ??
          _getFolderNamesWithDB();
      var displayOrder = maxValue(targetFolder) + 1;
      for (var item in items) {
        var exists = _db.select(
          """
          select 1 from "$targetFolder"
          where id == ? and type == ?;
        """,
          [item.id, item.type.value],
        );
        if (exists.isEmpty) {
          _insertLocalFavoriteItem(targetFolder, item, displayOrder);
          displayOrder++;
        }
        _copyFollowInfo(allFolders, targetFolder, item);
        for (var folder in allFolders) {
          if (folder == targetFolder) continue;
          _db.execute(
            """
            delete from "$folder"
            where id == ? and type == ?;
          """,
            [item.id, item.type.value],
          );
        }
      }
    } catch (e) {
      Log.error("Batch Move Favorites To Folder", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    for (var folder in _getFolderNamesWithDB()) {
      counts[folder] = count(folder);
    }
    refreshHashedIds();
    notifyListeners();
  }

  /// Deletes [name]. Its subfolders move up a level, or are deleted with it
  /// when [withSubfolders] is set. Returns every folder deleted.
  List<String> deleteFolder(String name, {bool withSubfolders = false}) {
    var tree = folderTree;
    var deleted = [
      name,
      if (withSubfolders) ...tree.descendantsOf(name),
    ];
    _db.execute("BEGIN TRANSACTION");
    try {
      for (var folder in deleted) {
        _db.execute('drop table "$folder";');
        _db.execute(
          "delete from folder_order where folder_name == ?;",
          [folder],
        );
        // Otherwise a later folder of this name would inherit the link.
        _db.execute(
          "delete from folder_sync where folder_name == ?;",
          [folder],
        );
        if (_folderTreeUsable) {
          _db.execute(
            "delete from $_folderTreeTable where folder_name == ?;",
            [folder],
          );
        }
      }
      if (_folderTreeUsable && !withSubfolders) {
        // Promoted children keep their place: folder_order already lists
        // them right after the folder that is going away.
        var parent = tree.parentOf(name);
        if (parent == null) {
          _db.execute(
            "delete from $_folderTreeTable where parent == ?;",
            [name],
          );
        } else {
          _db.execute(
            "update $_folderTreeTable set parent = ? where parent == ?;",
            [parent, name],
          );
        }
      }
    } catch (e) {
      _db.execute("ROLLBACK");
      rethrow;
    }
    _db.execute("COMMIT");
    // Deleting an old folder that held the layout table's name frees it.
    if (!_folderTreeUsable) _ensureBookkeepingTables();
    _folderTree = null;
    for (var folder in deleted) {
      counts.remove(folder);
    }
    refreshHashedIds();
    notifyListeners();
    return deleted;
  }

  void deleteComicWithId(String folder, String id, ComicType type) {
    LocalFavoriteImageProvider.delete(id, type.value);
    _db.execute(
      """
      delete from "$folder"
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (counts[folder] != null) {
      counts[folder] = counts[folder]! - 1;
    } else {
      counts[folder] = count(folder);
    }
    reduceHashedId(id, type.value);
    notifyListeners();
  }

  void batchDeleteComics(String folder, List<FavoriteItem> comics) {
    _db.execute("BEGIN TRANSACTION");
    try {
      for (var comic in comics) {
        LocalFavoriteImageProvider.delete(comic.id, comic.type.value);
        _db.execute(
          """
          delete from "$folder"
          where id == ? and type == ?;
        """,
          [comic.id, comic.type.value],
        );
      }
      if (counts[folder] != null) {
        counts[folder] = counts[folder]! - comics.length;
      } else {
        counts[folder] = count(folder);
      }
    } catch (e) {
      Log.error("Batch Delete Comics", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    for (var comic in comics) {
      reduceHashedId(comic.id, comic.type.value);
    }
    notifyListeners();
  }

  /// Removes [comics] from every folder, or only from [inFolders] when given.
  void batchDeleteComicsInAllFolders(
    List<ComicID> comics, {
    List<String>? inFolders,
  }) {
    _db.execute("BEGIN TRANSACTION");
    var folderNames = inFolders?.where(existsFolder).toList() ??
        _getFolderNamesWithDB();
    try {
      for (var comic in comics) {
        LocalFavoriteImageProvider.delete(comic.id, comic.type.value);
        for (var folder in folderNames) {
          _db.execute(
            """
            delete from "$folder"
            where id == ? and type == ?;
          """,
            [comic.id, comic.type.value],
          );
        }
      }
    } catch (e) {
      Log.error("Batch Delete Comics in All Folders", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    initCounts();
    _db.execute("COMMIT");
    // With a scope the comic may remain elsewhere; initCounts re-reads the ids.
    if (inFolders == null) {
      for (var comic in comics) {
        var hash = comic.id.hashCode ^ comic.type.value;
        _hashedIds.remove(hash);
      }
    }
    notifyListeners();
  }

  Future<int> removeInvalid() async {
    int count = 0;
    await Future.microtask(() {
      var all = allComics();
      for (var c in all) {
        var comicSource = c.type.comicSource;
        if ((c.type == ComicType.local &&
                LocalManager().find(c.id, c.type) == null) ||
            (c.type != ComicType.local && comicSource == null)) {
          deleteComicWithId(c.folder, c.id, c.type);
          count++;
        }
      }
    });
    return count;
  }

  Future<void> clearAll() async {
    DatabaseGateway.instance.closeManaged(_dbPath);
    await deleteSqliteDatabase(_dbPath);
    await init();
  }

  void reorder(List<FavoriteItem> newFolder, String folder) async {
    if (!existsFolder(folder)) {
      throw Exception("Failed to reorder: folder not found");
    }
    _db.execute("BEGIN TRANSACTION");
    try {
      for (int i = 0; i < newFolder.length; i++) {
        _db.execute(
          """
          update "$folder"
          set display_order = ?
          where id == ? and type == ?;
        """,
          [i, newFolder[i].id, newFolder[i].type.value],
        );
      }
    } catch (e) {
      Log.error("Reorder", e.toString());
      _db.execute("ROLLBACK");
      return;
    }
    _db.execute("COMMIT");
    notifyListeners();
  }

  void rename(String before, String after) {
    if (existsFolder(after) || isReservedFolderName(after)) {
      throw "Name already exists!";
    }
    if (after.contains('"')) {
      throw "Invalid name";
    }
    _db.execute("BEGIN TRANSACTION");
    try {
      var table = before;
      if (before.toLowerCase() == after.toLowerCase()) {
        // Table names ignore letter case, so SQLite refuses a rename that only
        // changes it; going through another name gets there.
        table = "$before\u0001renaming";
        _db.execute('ALTER TABLE "$before" RENAME TO "$table";');
      }
      _db.execute("""
        ALTER TABLE "$table"
        RENAME TO "$after";
      """);
      _db.execute(
        """
        update folder_order
        set folder_name = ?
        where folder_name == ?;
      """,
        [after, before],
      );
      _db.execute(
        """
        update folder_sync
        set folder_name = ?
        where folder_name == ?;
      """,
        [after, before],
      );
      if (_folderTreeUsable) {
        // Same cleanup as createFolder: stale links naming [after] go first.
        _db.execute(
          "delete from $_folderTreeTable where folder_name == ? or parent == ?;",
          [after, after],
        );
        _db.execute(
          "update $_folderTreeTable set folder_name = ? where folder_name == ?;",
          [after, before],
        );
        _db.execute(
          "update $_folderTreeTable set parent = ? where parent == ?;",
          [after, before],
        );
      }
    } catch (e) {
      _db.execute("ROLLBACK");
      rethrow;
    }
    _db.execute("COMMIT");
    if (!_folderTreeUsable) _ensureBookkeepingTables();
    _folderTree = null;
    counts[after] = counts[before] ?? 0;
    counts.remove(before);
    notifyListeners();
  }

  void onRead(String id, ComicType type) async {
    final moveMode =
        appdata.settings['moveFavoriteAfterRead']?.toString() ?? 'none';
    if (moveMode == "none") {
      markAsRead(id, type);
      return;
    }
    // Every followed folder holding this comic gets its flag cleared: the flag
    // is per folder row, and leaving a duplicate row set would let the update
    // mark come back from whichever row the list happens to keep (#263).
    var followedFolders = FollowUpdateScope.folders().toSet();
    var changed = false;
    // Refreshed once after the loop: the comic can sit in several followed
    // folders, and each refresh reloads the whole follow-updates list.
    var clearedFollowFlag = false;
    for (final folder in folderNames) {
      var rows = _db.select(
        """
        select * from "$folder"
        where id == ? and type == ?;
      """,
        [id, type.value],
      );
      if (rows.isNotEmpty) {
        var newTime = DateTime.now()
            .toIso8601String()
            .replaceFirst("T", " ")
            .substring(0, 19);
        String updateLocationSql = "";
        if (moveMode == "end") {
          int maxValue =
              _db.select("""
            SELECT MAX(display_order) AS max_value
            FROM "$folder";
          """).firstOrNull?["max_value"] ??
              0;
          updateLocationSql = "display_order = ${maxValue + 1},";
        } else if (moveMode == "start") {
          int minValue =
              _db.select("""
            SELECT MIN(display_order) AS min_value
            FROM "$folder";
          """).firstOrNull?["min_value"] ??
              0;
          updateLocationSql = "display_order = ${minValue - 1},";
        }
        // Clearing the flag here is also a read assertion: stamp
        // flag_update_time so a cross-device merge can rank this read against a
        // remote unread mark (see mergeUpdateInfoInto). Same as markAsRead.
        if (followedFolders.contains(folder)) {
          _markFollowRowRead(folder, id, type);
        }
        _db.execute(
          """
            UPDATE "$folder"
            SET
              $updateLocationSql
              time = ?
            WHERE id == ? and type == ?;
          """,
          [newTime, id, type.value],
        );
        if (followedFolders.contains(folder)) {
          clearedFollowFlag = true;
        }
        changed = true;
      }
    }
    if (clearedFollowFlag) {
      updateFollowUpdatesUI();
    }
    if (changed) {
      notifyListeners();
    }
  }

  List<FavoriteItem> searchInFolder(String folder, String keyword) {
    var keywordList = keyword.split(" ");
    keyword = keywordList.first;
    keyword = "%$keyword%";
    var res = _db.select(
      """
      SELECT * FROM "$folder" 
      WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;
    """,
      [keyword, keyword, keyword, keyword],
    );
    var comics = res.map((e) => FavoriteItem.fromRow(e)).toList();
    bool test(FavoriteItem comic, String keyword) {
      if (comic.name.contains(keyword)) {
        return true;
      } else if (comic.author.contains(keyword)) {
        return true;
      } else if (comic.tags.any((element) => element.contains(keyword))) {
        return true;
      }
      return false;
    }

    for (var i = 1; i < keywordList.length; i++) {
      comics = comics
          .where((element) => test(element, keywordList[i]))
          .toList();
    }
    return comics;
  }

  List<FavoriteItem> search(String keyword) {
    var keywordList = keyword.split(" ");
    keyword = keywordList.first;
    var comics = <FavoriteItem>{};
    for (var table in folderNames) {
      keyword = "%$keyword%";
      var res = _db.select(
        """
        SELECT * FROM "$table" 
        WHERE name LIKE ? OR author LIKE ? OR tags LIKE ? OR translated_tags LIKE ?;
      """,
        [keyword, keyword, keyword, keyword],
      );
      for (var comic in res) {
        comics.add(FavoriteItem.fromRow(comic));
      }
      if (comics.length > 200) {
        break;
      }
    }

    bool test(FavoriteItem comic, String keyword) {
      keyword = keyword.trim();
      if (keyword.isEmpty) {
        return true;
      }
      if (comic.name.contains(keyword)) {
        return true;
      } else if (comic.author.contains(keyword)) {
        return true;
      } else if (comic.tags.any((element) => element.contains(keyword))) {
        return true;
      }
      return false;
    }

    return comics.where((element) {
      for (var i = 1; i < keywordList.length; i++) {
        if (!test(element, keywordList[i])) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  void editTags(String id, String folder, List<String> tags) {
    _db.execute(
      """
        update "$folder"
        set tags = ?
        where id == ?;
      """,
      [jsonEncode(tags), id],
    );
    notifyListeners();
  }

  bool isExist(String id, ComicType type) {
    var hash = id.hashCode ^ type.value;
    return _hashedIds.containsKey(hash);
  }

  void updateTitle(String id, ComicType type, String title) {
    final folders = find(id, type);
    if (folders.isEmpty) return;
    var changed = false;
    _db.execute('BEGIN TRANSACTION');
    try {
      for (final folder in folders) {
        _db.execute(
          'UPDATE "$folder" SET name = ? WHERE id = ? AND type = ? AND name IS NOT ?',
          [title, id, type.value, title],
        );
        if (_db.updatedRows > 0) changed = true;
      }
      _db.execute('COMMIT');
    } catch (_) {
      _db.execute('ROLLBACK');
      rethrow;
    }
    if (changed) notifyListeners();
  }

  Future<bool> refreshComicInfo(
    String folder,
    FavoriteItem comic, {
    required bool Function() isCanceled,
  }) async {
    final load = comic.type.comicSource?.loadComicInfo;
    if (load == null) return false;
    for (var attempt = 1; !isCanceled(); attempt++) {
      final ComicDetails details;
      try {
        details = (await load(comic.id)).data;
      } catch (_) {
        if (attempt == 3) rethrow;
        continue;
      }
      if (isCanceled() ||
          !existsFolder(folder) ||
          !comicExists(folder, comic.id, comic.type)) {
        return false;
      }
      if (details.title.trim().isNotEmpty) comic.name = details.title;
      comic.coverPath = details.cover;
      comic.author =
          details.subTitle ?? details.tags['author']?.firstOrNull ?? comic.author;
      comic.tags = [
        for (final group in details.tags.entries)
          if (!const {'author', 'artist', 'time'}.contains(
            group.key.toLowerCase(),
          ))
            for (final tag in group.value) '${group.key}:$tag',
      ];
      updateInfo(folder, comic);
      return true;
    }
    return false;
  }

  void updateInfo(
    String folder,
    FavoriteItem comic, [
    bool notify = true,
    bool mirror = true,
  ]) {
    _db.execute(
      """
      update "$folder"
      set name = ?, author = ?, cover_path = ?, tags = ?
      where id == ? and type == ?;
    """,
      [
        comic.name,
        comic.author,
        comic.coverPath,
        jsonEncode(comic.tags),
        comic.id,
        comic.type.value,
      ],
    );
    if (mirror) {
      try {
        const ComicStateRepository().mirrorComic(comic);
      } catch (_) {}
    }
    if (notify) {
      notifyListeners();
    }
  }

  String folderToJson(String folder) {
    var res = _db.select("""
      select * from "$folder";
    """);
    return jsonEncode({
      "info": "Generated by Venera",
      "name": folder,
      "comics": res.map((e) => FavoriteItem.fromRow(e).toJson()).toList(),
    });
  }

  /// Imports a folder written by [folderToJson] under [parent] (null for the
  /// top level) and returns its name. Old exports carry no nesting, so the
  /// format is unchanged.
  String fromJson(String json, {String? parent}) {
    var data = jsonDecode(json);
    var folder = data["name"];
    if (folder == null || folder is! String) {
      throw "Invalid data";
    }
    if (existsFolder(folder) || isReservedFolderName(folder)) {
      int i = 0;
      while (existsFolder("$folder($i)")) {
        i++;
      }
      folder = "$folder($i)";
    }
    createFolder(folder);
    if (parent != null && _folderTreeUsable && existsFolder(parent)) {
      moveFolder(folder, parent);
    }
    for (var comic in data["comics"]) {
      try {
        addComic(folder, FavoriteItem.fromJson(comic));
      } catch (e) {
        Log.error("Import Data", e.toString());
      }
    }
    return folder;
  }

  void prepareTableForFollowUpdates(String table, [bool clearData = true]) {
    _ensureUpdateColumns(_db, table);
    if (clearData) {
      for (final row in _db.select('select id, type from "$table"')) {
        _markFollowRowRead(table, row['id'], ComicType(row['type']));
      }
    }
  }

  static Set<String> _columnsOf(CommonDatabase db, String table) {
    return db
        .select('pragma table_info("$table");')
        .map((e) => e["name"] as String)
        .toSet();
  }

  /// Adds missing follow-update columns to older folder tables.
  static void _ensureUpdateColumns(CommonDatabase db, String table) {
    var columns = _columnsOf(db, table);
    for (final entry in {
      'follow_state': 'text',
      'last_update_event': 'int',
    }.entries) {
      if (!columns.contains(entry.key)) {
        db.execute(
          'alter table "$table" add column ${entry.key} ${entry.value};',
        );
      }
    }
    if (!columns.contains("last_update_time")) {
      db.execute("""
        alter table "$table"
        add column last_update_time TEXT;
      """);
    }
    if (!columns.contains("has_new_update")) {
      db.execute("""
        alter table "$table"
        add column has_new_update int;
      """);
    }
    if (!columns.contains("last_check_time")) {
      db.execute("""
        alter table "$table"
        add column last_check_time int;
      """);
    }
    if (!columns.contains("flag_update_time")) {
      db.execute("""
        alter table "$table"
        add column flag_update_time int;
      """);
    }
    if (!columns.contains('last_failed_check_time')) {
      db.execute('alter table "$table" add column last_failed_check_time int');
    }
  }

  static bool _isFavoriteFolderTableOf(CommonDatabase db, String table) {
    if (_nonFavoriteTables.contains(table) || table.startsWith('sqlite_')) {
      return false;
    }
    const requiredColumns = {
      'id',
      'name',
      'author',
      'tags',
      'cover_path',
      'time',
    };
    return _columnsOf(db, table).containsAll(requiredColumns);
  }

  static List<String> _favoriteFolderTablesOf(CommonDatabase db) {
    return db
        .select("SELECT name FROM sqlite_master WHERE type='table';")
        .map((e) => e["name"] as String)
        .where((table) => _isFavoriteFolderTableOf(db, table))
        .toList();
  }

  /// Captures every row carrying follow-update bookkeeping, so it can be
  /// merged back after a backup import replaces the database wholesale.
  static FollowUpdateInfoSnapshot snapshotUpdateInfoOf(CommonDatabase db) {
    var result = <String, List<FollowUpdateInfoRow>>{};
    for (var table in _favoriteFolderTablesOf(db)) {
      var columns = _columnsOf(db, table);
      var hasTime = columns.contains('last_update_time');
      var hasFlag = columns.contains('has_new_update');
      var hasCheck = columns.contains('last_check_time');
      var hasFlagTime = columns.contains('flag_update_time');
      var hasState = columns.contains('follow_state');
      var hasEvent = columns.contains('last_update_event');
      if (!hasTime &&
          !hasFlag &&
          !hasCheck &&
          !hasFlagTime &&
          !hasState &&
          !hasEvent) {
        continue;
      }
      // A read that cleared the flag (has_new_update == 0, flag_update_time set)
      // must be captured too — that's how a read on another device propagates
      // through the merge. So the flag-time presence is its own capture reason.
      var conditions = [
        if (hasFlag) 'has_new_update == 1',
        if (hasTime) 'last_update_time is not null',
        if (hasCheck) 'last_check_time is not null',
        if (hasFlagTime) 'flag_update_time is not null',
        if (hasState) 'follow_state is not null',
        if (hasEvent) 'last_update_event is not null',
      ];
      var rows = db.select(
        'select * from "$table" where ${conditions.join(' or ')};',
      );
      var snapshot = <FollowUpdateInfoRow>[];
      for (var row in rows) {
        var id = row['id'];
        var type = row['type'];
        if (id is! String || type is! int) {
          continue;
        }
        snapshot.add((
          id: id,
          type: type,
          lastUpdateTime: hasTime ? row['last_update_time'] as String? : null,
          hasNewUpdate: hasFlag && row['has_new_update'] == 1,
          lastCheckTime: hasCheck
              ? (row['last_check_time'] as num?)?.toInt()
              : null,
          flagUpdateTime: hasFlagTime
              ? (row['flag_update_time'] as num?)?.toInt()
              : null,
          followState: hasState ? row['follow_state'] as String? : null,
          lastUpdateEvent: hasEvent ? row['last_update_event'] as int? : null,
        ));
      }
      if (snapshot.isNotEmpty) {
        result[table] = snapshot;
      }
    }
    return result;
  }

  /// Re-applies a pre-import [snapshot] onto the just-imported database.
  ///
  /// Backups replace the favorites database wholesale, but follow-update
  /// bookkeeping is written by each device's own update checks and may be
  /// missing or stale in the incoming backup — without this merge, a startup
  /// or catch-up sync download silently erased every unread update mark while
  /// the follow-update task history kept counting them (#106).
  ///
  /// Per (id, type) row that exists on both sides:
  /// - `has_new_update` is arbitrated by `flag_update_time` (the epoch-ms of
  ///   the last time either device set the flag to 1 by a check or cleared it
  ///   to 0 by a read): the more recent assertion wins its value. This lets a
  ///   read on one device propagate the cleared flag to another — the reason a
  ///   read comic used to stay stuck in the follow list after a cross-device
  ///   sync. When only one side carries a timestamp (the other predates the
  ///   column), that dated side wins, since an undated value is by definition
  ///   from an older build and thus older in time. When NEITHER side has a
  ///   timestamp (both legacy), it falls back to the sticky OR that #106
  ///   introduced, so an unread mark is still never silently lost.
  ///   Exception: when both sides are dated and hold the same
  ///   `last_update_time`, a read on either side wins regardless of order. A
  ///   check raises the flag only when its baseline differs, so a flag for an
  ///   update the other device already read comes from a device that checked
  ///   before receiving that read; its newer timestamp must not resurrect it.
  /// - `last_update_time` / `last_check_time` follow the freshest check: they
  ///   are restored from the snapshot only when its check is at least as
  ///   recent as the imported row's. Restoring a stale baseline would make
  ///   the next check re-flag comics the user already read; keeping a newer
  ///   imported one preserves the other device's later observation.
  ///
  /// Rows or folders absent from the imported database are skipped: the
  /// backup deleted them, and the merge must not resurrect anything.
  static void mergeUpdateInfoInto(
    CommonDatabase db,
    FollowUpdateInfoSnapshot snapshot,
  ) {
    if (snapshot.isEmpty) {
      return;
    }
    db.execute('begin;');
    try {
      _mergeFollowUpdateInfo(db, snapshot);
      db.execute('commit;');
    } catch (_) {
      db.execute('rollback;');
      rethrow;
    }
  }

  static void _mergeFollowUpdateInfo(
    CommonDatabase db,
    FollowUpdateInfoSnapshot snapshot,
  ) {
    var tables = _favoriteFolderTablesOf(db).toSet();
    for (var entry in snapshot.entries) {
      var table = entry.key;
      if (!tables.contains(table)) {
        continue;
      }
      _ensureUpdateColumns(db, table);
      // SQLite evaluates every RHS against the pre-update row, so the
      // columns read inside these CASEs see the imported values even though
      // the same statement also reassigns them.
      // ?1 flag time, ?2 flag, ?3 update time, ?4 check time (0 if none),
      // ?5 check time: snapshot (this device); bare columns = imported.
      const sameUpdate =
          '?1 is not null and flag_update_time is not null '
          'and ?3 is not null and ?3 == last_update_time';
      var statement = db.prepare("""
          update "$table" set
            has_new_update = case
              when $sameUpdate then coalesce(has_new_update, 0) & ?2
              when ?1 is not null and flag_update_time is not null
                then case when ?1 >= flag_update_time
                  then ?2 else coalesce(has_new_update, 0) end
              when ?1 is not null then ?2
              when flag_update_time is not null then coalesce(has_new_update, 0)
              else (coalesce(has_new_update, 0) | ?2) end,
            flag_update_time = case
              when $sameUpdate and ?2 != coalesce(has_new_update, 0)
                then case when ?2 == 0 then ?1 else flag_update_time end
              when ?1 is not null and (flag_update_time is null or ?1 >= flag_update_time)
                then ?1
              else flag_update_time end,
            last_update_time = case
              when ?4 >= coalesce(last_check_time, 0) and ?3 is not null then ?3
              else last_update_time end,
            last_check_time = case
              when ?4 >= coalesce(last_check_time, 0) and ?5 is not null then ?5
              else last_check_time end
          where id == ?6 and type == ?7;
        """);
      try {
        for (var row in entry.value) {
          final imported = db.select(
            'select * from "$table" where id = ? and type = ?',
            [row.id, row.type],
          ).firstOrNull;
          if (imported == null) continue;
          final localState = ChapterFollowState.decode(row.followState);
          final remoteState = ChapterFollowState.decode(
            imported['follow_state'],
          );
          if (localState != null || remoteState != null) {
            // Reuse date arbitration below for the date flag alone.
            db.execute(
              'update "$table" set has_new_update = ? where id = ? and type = ?',
              [
                remoteState?.dateUnread == true ||
                        (remoteState == null && imported['has_new_update'] == 1)
                    ? 1
                    : 0,
                row.id,
                row.type,
              ],
            );
          }
          statement.execute([
            row.flagUpdateTime,
            (localState?.dateUnread ?? row.hasNewUpdate) ? 1 : 0,
            row.lastUpdateTime,
            row.lastCheckTime ?? 0,
            row.lastCheckTime,
            row.id,
            row.type,
          ]);
          if (localState != null || remoteState != null) {
            final state = localState ?? remoteState!;
            if (localState != null && remoteState != null) {
              state.merge(remoteState);
              if ((imported['last_check_time'] as int? ?? 0) >
                  (row.lastCheckTime ?? 0)) {
                state.mode = remoteState.mode;
              }
            }
            state.dateUnread =
                db.select(
                  'select has_new_update from "$table" where id = ? and type = ?',
                  [row.id, row.type],
                ).first['has_new_update'] ==
                1;
            db.execute(
              'update "$table" set follow_state = ?, has_new_update = ? where id = ? and type = ?',
              [state.encode(), state.hasUnread ? 1 : 0, row.id, row.type],
            );
          }
          if (row.lastUpdateEvent != null) {
            db.execute(
              'update "$table" set last_update_event = max(coalesce(last_update_event, 0), ?) where id = ? and type = ?',
              [row.lastUpdateEvent, row.id, row.type],
            );
          }
        }
      } finally {
        statement.dispose();
      }
    }
  }

  /// See [snapshotUpdateInfoOf]. Returns an empty snapshot (never throws) so
  /// a bookkeeping failure can't abort the import that calls it.
  FollowUpdateInfoSnapshot snapshotUpdateInfo() {
    if (!isInitialized) {
      return const {};
    }
    try {
      return snapshotUpdateInfoOf(_db);
    } catch (e, s) {
      Log.error("Follow Updates", "Failed to snapshot update info: $e", s);
      return const {};
    }
  }

  /// See [mergeUpdateInfoInto]. Failures are logged, not thrown — a merge
  /// problem must not fail the whole import.
  void mergeUpdateInfo(FollowUpdateInfoSnapshot snapshot) {
    if (!isInitialized || snapshot.isEmpty) {
      return;
    }
    try {
      mergeUpdateInfoInto(_db, snapshot);
    } catch (e, s) {
      Log.error("Follow Updates", "Failed to merge update info: $e", s);
    }
  }

  /// Commit a comic's folder copies together so retries cannot lose an event.
  bool applyFollowChecks(
    List<String> folders,
    FavoriteItem item, {
    required String mode,
    String? updateTime,
    Set<String>? chapters,
  }) {
    var updated = false;
    _db.execute('begin');
    try {
      final tables = _existingFolders(folders);
      var updateEvent = DateTime.now().millisecondsSinceEpoch;
      // Recovery uses the maximum marker across copies, including synced clocks.
      for (final folder in tables) {
        _ensureUpdateColumns(_db, folder);
        final previousEvent = _db.select(
          'select last_update_event from "$folder" where id = ? and type = ?',
          [item.id, item.type.value],
        ).firstOrNull?['last_update_event'] as int?;
        if (previousEvent != null && previousEvent >= updateEvent) {
          updateEvent = previousEvent + 1;
        }
      }
      for (final folder in tables) {
        updateInfo(folder, item, false, false);
        updated =
            applyFollowCheck(
              folder,
              item.id,
              item.type,
              mode: mode,
              updateTime: updateTime,
              chapters: chapters,
              updateEvent: updateEvent,
            ) ||
            updated;
      }
      _db.execute('commit');
      return updated;
    } catch (_) {
      _db.execute('rollback');
      rethrow;
    }
  }

  /// Called inside the update write queue; compare with the current DB row.
  bool applyFollowCheck(
    String folder,
    String id,
    ComicType type, {
    required String mode,
    String? updateTime,
    Set<String>? chapters,
    int? updateEvent,
  }) {
    if (!counts.containsKey(folder)) return false;
    _ensureUpdateColumns(_db, folder);
    final row = _db.select(
      'select * from "$folder" where id = ? and type = ?',
      [id, type.value],
    ).firstOrNull;
    if (row == null) return false;
    final previous = row['follow_state'] as String?;
    var state = ChapterFollowState.decode(previous);
    var changed = false;
    var updated = false;
    final now = DateTime.now().millisecondsSinceEpoch;
    if (mode == 'chapter') {
      final initialize = state == null || state.mode != 'chapter';
      state ??= ChapterFollowState(
        mode: 'chapter',
        known: {},
        read: {},
        dateUnread: row['has_new_update'] == 1,
      );
      final oldCount = state.known.length;
      updated = state.check(chapters!, initialize: initialize);
      changed = initialize || state.known.length != oldCount;
    } else {
      final switching = state != null && state.mode != 'date';
      updated =
          !switching &&
          updateTime != null &&
          updateTime != row['last_update_time'];
      if (state != null && updateTime != null) {
        changed = switching || (updated && !state.dateUnread);
        state.mode = 'date';
        state.dateUnread |= updated;
      }
    }
    final event = updated
        ? updateEvent ??
              (now > (row['last_update_event'] as int? ?? 0)
                  ? now
                  : (row['last_update_event'] as int) + 1)
        : row['last_update_event'];
    _db.execute(
      '''
      update "$folder" set last_check_time = ?,
        has_new_update = ?,
        flag_update_time = case when ? then ? else flag_update_time end,
        last_update_event = ?,
        last_update_time = case when ? then ? else last_update_time end
        ${changed ? ', follow_state = ?' : ''}
      where id = ? and type = ?
    ''',
      [
        now,
        (state?.hasUnread ?? (row['has_new_update'] == 1 || updated)) ? 1 : 0,
        updated && mode == 'date' ? 1 : 0,
        now,
        event,
        mode == 'date' && updateTime != null ? 1 : 0,
        updateTime,
        if (changed) state!.encode(),
        id,
        type.value,
      ],
    );
    return updated;
  }

  void updateUpdateTime(
    String folder,
    String id,
    ComicType type,
    String updateTime,
  ) {
    applyFollowCheck(folder, id, type, mode: 'date', updateTime: updateTime);
  }

  void updateCheckTime(String folder, String id, ComicType type) {
    _db.execute(
      """
      update "$folder"
      set last_check_time = ?
      where id == ? and type == ?;
    """,
      [DateTime.now().millisecondsSinceEpoch, id, type.value],
    );
  }

  void recordFailedCheck(List<String> folders, String id, ComicType type) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _db.execute('begin');
    try {
      for (final folder in folders) {
        if (!counts.containsKey(folder)) continue;
        _db.execute(
          'update "$folder" set last_failed_check_time = ? where id = ? and type = ?',
          [now, id, type.value],
        );
      }
      _db.execute('commit');
    } catch (_) {
      _db.execute('rollback');
      rethrow;
    }
  }

  List<FavoriteItemWithUpdateInfo> getUpdates(String folder) {
    if (!existsFolder(folder)) {
      return [];
    }
    var res = _db.select("""
      select * from "$folder"
      where has_new_update == 1;
    """);
    return res
        .map(
          (e) => FavoriteItemWithUpdateInfo(
            FavoriteItem.fromRow(e),
            e['last_update_time'],
            e['has_new_update'] == 1,
            e['last_check_time'],
            e['last_failed_check_time'],
          ),
        )
        .toList();
  }

  /// Keeps only folders that actually exist, tested against the cached folder
  /// set. [existsFolder] rebuilds the folder list (and runs a schema check per
  /// folder) on each call, which is too costly for the follow-update paths that
  /// run per rebuild or per comic (#263).
  List<String> _existingFolders(List<String> folders) {
    if (folders.isEmpty) return const [];
    var known = counts.keys.toSet();
    return folders.where(known.contains).toList();
  }

  /// Counts flagged comics across [folders], counting a comic favorited in
  /// several of them once (#263). `union` (not `union all`) does the dedupe on
  /// the (id, type) identity the folder tables are keyed by.
  int countUpdatesIn(List<String> folders) {
    if (!isInitialized) return 0;
    var tables = _existingFolders(folders);
    if (tables.isEmpty) return 0;
    var union = tables
        .map((f) => 'select id, type from "$f" where has_new_update == 1')
        .join(' union ');
    return _db.select('select count(*) as c from ($union);').first['c'];
  }

  /// Columns [FavoriteItem.fromRow] and the update-info wrapper read. Listed
  /// explicitly because the union below needs every branch to line up, and
  /// because skipping the columns nobody reads (display_order,
  /// translated_tags, flag_update_time) measurably cuts the row fetch.
  static const _followUpdateColumns = [
    'id',
    'name',
    'author',
    'type',
    'tags',
    'cover_path',
    'time',
    'authors',
    'comic_status',
    'update_time_meta',
    'extra_meta',
    'last_update_time',
    'has_new_update',
    'last_check_time',
    'last_failed_check_time',
    'last_update_event',
  ];

  /// Rows of [folders] deduplicated by (id, type) — one row per comic even when
  /// it is favorited in several of them.
  ///
  /// The dedupe happens in SQL rather than after building the rows: a comic in
  /// five folders used to be materialized five times and four thrown away, and
  /// object construction (three JSON decodes per row) dominated the load once
  /// the scope could cover the whole library. Measured on 10k rows over 20
  /// folders (3k distinct comics): 110ms building every row, 25ms this way.
  ///
  /// `has_new_update` is aggregated so a comic flagged in ANY folder shows as
  /// updated; the remaining columns come from whichever row SQLite groups on,
  /// which is fine because the check writes them to every folder holding the
  /// comic (see [updateComic]).
  @visibleForTesting
  static List<FavoriteItemWithUpdateInfo> queryComicsWithUpdatesInfoIn(
    List<String> folders,
    CommonDatabase db, {
    ({String id, ComicType type})? onlyComic,
  }) {
    if (folders.isEmpty) {
      // Growable: callers sort the result, and sort() throws on an
      // unmodifiable list even when it is empty.
      return [];
    }
    var branches = <String>[];
    for (var folder in folders) {
      // A folder that never carried follow-update bookkeeping is missing those
      // columns; substitute nulls so its branch still lines up with the rest.
      var present = _columnsOf(db, folder);
      var selected = _followUpdateColumns
          .map((c) => present.contains(c) ? '"$c"' : 'null as "$c"')
          .join(', ');
      branches.add('select $selected from "$folder"');
    }
    var columns = _followUpdateColumns
        .map((c) => c == 'last_update_event' ? 'max("$c") as "$c"' : '"$c"')
        .join(', ');
    var res = db.select(
      '''
      select $columns, max(coalesce("has_new_update", 0)) as any_update
      from (${branches.join(' union all ')})
      ${onlyComic == null ? '' : 'where id = ? and type = ?'}
      group by "id", "type";
    ''', [if (onlyComic != null) ...[onlyComic.id, onlyComic.type.value]]);
    return res
        .map(
          (e) => FavoriteItemWithUpdateInfo(
            FavoriteItem.fromRow(e),
            e['last_update_time'],
            e['any_update'] == 1,
            e['last_check_time'],
            e['last_failed_check_time'],
          ),
        )
        .toList();
  }

  /// Rows of [folders] as one list, keeping the first occurrence of a comic
  /// that sits in more than one of them.
  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfoIn(
    List<String> folders, {
    ({String id, ComicType type})? onlyComic,
  }) {
    if (!isInitialized) return [];
    return queryComicsWithUpdatesInfoIn(
      _existingFolders(folders), _db, onlyComic: onlyComic,
    );
  }

  /// Same as [getComicsWithUpdatesInfoIn] but off the UI thread, for a scope
  /// large enough that the query would jank the page transition.
  Future<List<FavoriteItemWithUpdateInfo>> getComicsWithUpdatesInfoInAsync(
    List<String> folders,
  ) {
    if (!isInitialized) return Future.value([]);
    var tables = _existingFolders(folders);
    if (tables.isEmpty) return Future.value([]);
    return DatabaseGateway.instance.isolateOp(
      _dbPath,
      (db) async => queryComicsWithUpdatesInfoIn(tables, db),
    );
  }

  static List<FavoriteItemWithUpdateInfo> _queryComicsWithUpdatesInfo(
    String folder,
    CommonDatabase db,
  ) {
    final columns = _followUpdateColumns.join(', ');
    var res = db.select("""
      select $columns from "$folder";
    """);
    return res
        .map(
          (e) => FavoriteItemWithUpdateInfo(
            FavoriteItem.fromRow(e),
            e['last_update_time'],
            e['has_new_update'] == 1,
            e['last_check_time'],
            e['last_failed_check_time'],
          ),
        )
        .toList();
  }

  List<FavoriteItemWithUpdateInfo> getComicsWithUpdatesInfo(String folder) {
    if (!existsFolder(folder)) {
      return [];
    }
    return _queryComicsWithUpdatesInfo(folder, _db);
  }

  /// Follow-update bookkeeping of one comic, from the first of [folders] that
  /// holds it. Runs per comic card, so membership is tested against the cached
  /// folder set instead of [existsFolder], which rebuilds the folder list (and
  /// runs a schema check per folder) on every call (#263). A read clears the
  /// flag in every followed folder, so any row that holds it answers the same.
  FavoriteItemWithUpdateInfo? getComicWithUpdatesInfoIn(
    List<String> folders,
    String id,
    ComicType type,
  ) {
    if (!isInitialized || folders.isEmpty) {
      return null;
    }
    // Runs per comic card. Most comics aren't favorited at all, and without
    // this O(1) memory check each one paid a query per followed folder (#263).
    if (!isExist(id, type)) {
      return null;
    }
    for (var folder in _existingFolders(folders)) {
      var res = _db.select(
        """
        select * from "$folder"
        where id == ? and type == ?;
      """,
        [id, type.value],
      );
      if (res.isEmpty) {
        continue;
      }
      var row = res.first;
      return FavoriteItemWithUpdateInfo(
        FavoriteItem.fromRow(row),
        row['last_update_time'],
        row['has_new_update'] == 1,
        row['last_check_time'],
        row['last_failed_check_time'],
      );
    }
    return null;
  }

  FavoriteItemWithUpdateInfo? getComicWithUpdatesInfo(
    String folder,
    String id,
    ComicType type,
  ) {
    if (!existsFolder(folder)) {
      return null;
    }
    var res = _db.select(
      """
      select * from "$folder"
      where id == ? and type == ?;
    """,
      [id, type.value],
    );
    if (res.isEmpty) {
      return null;
    }
    var row = res.first;
    return FavoriteItemWithUpdateInfo(
      FavoriteItem.fromRow(row),
      row['last_update_time'],
      row['has_new_update'] == 1,
      row['last_check_time'],
      row['last_failed_check_time'],
    );
  }

  void _markFollowRowRead(String folder, String id, ComicType type) {
    _ensureUpdateColumns(_db, folder);
    final row = _db.select(
      'select follow_state from "$folder" where id = ? and type = ?',
      [id, type.value],
    ).firstOrNull;
    if (row == null) return;
    final state = ChapterFollowState.decode(row['follow_state']);
    state?.markRead();
    _db.execute(
      '''update "$folder" set has_new_update = 0,
      flag_update_time = ?, follow_state = ? where id = ? and type = ?''',
      [DateTime.now().millisecondsSinceEpoch, state?.encode(), id, type.value],
    );
  }

  void markAsRead(String id, ComicType type) {
    // Reading any comic funnels through here (onRead), so this stays cheap and
    // silent when follow-updates isn't configured at all.
    var folders = FollowUpdateScope.folders();
    if (folders.isEmpty) {
      return;
    }
    // Stamp flag_update_time so this clear can out-rank a remote flag on the
    // next sync merge: reading a comic on one device must propagate "read" to
    // the others, which the old sticky-OR merge could never express.
    for (var folder in _existingFolders(folders)) {
      _markFollowRowRead(folder, id, type);
    }
    // Refresh the follow-updates count badge on the home screen and the
    // follow-updates page list. Without this, reading a comic (which calls
    // onRead -> markAsRead when moveFavoriteAfterRead is "none") clears
    // has_new_update in the database but leaves the UI showing the stale
    // entry/count until the page is rebuilt. notifyListeners keeps any other
    // LocalFavoritesManager listeners in sync as well.
    updateFollowUpdatesUI();
    notifyListeners();
  }

  void close() {
    if (!isInitialized) return;
    isInitialized = false;
    DatabaseGateway.instance.closeManaged(_dbPath);
  }

  void notifyChanges() {
    notifyListeners();
  }
}
