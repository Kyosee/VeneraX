import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/source_platform.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/translations.dart';

const _source = 'backup_type_fixture';
const _tables = {
  'history.db': 'history',
  'local_favorite.db': 'Reading',
  'local.db': 'comics',
  'read_later.db': 'read_later',
};

void _insert(Database db, String file, int type, {String id = 'incoming'}) {
  final row = switch (file) {
    'history.db' => {
      'id': id,
      'title': 'Saved title',
      'subtitle': 'Author',
      'cover': 'cover',
      'time': 1790000000000,
      'type': type,
      'ep': 4,
      'page': 17,
      'readEpisode': '1,2,4',
      'max_page': 95,
      'chapter_group': 2,
      'chapter_id': 'chapter-$id',
      'hidden': 1,
    },
    'local_favorite.db' => {
      'id': id,
      'name': 'Favorite',
      'author': 'Author',
      'type': type,
      'tags': 'tag,other',
      'cover_path': 'cover',
      'time': '2026-11-01',
      'display_order': 7,
      'extra_meta': '{"saved":true}',
    },
    'local.db' => {
      'id': id,
      'title': 'Downloaded',
      'subtitle': 'Author',
      'tags': '[]',
      'directory': 'comic',
      'chapters': 'null',
      'cover': 'cover.jpg',
      'comic_type': type,
      'downloadedChapters': '["chapter"]',
      'created_at': 1790000000000,
      'description': 'Saved description',
    },
    _ => {
      'id': id,
      'title': 'Later',
      'subtitle': 'Author',
      'cover': 'cover',
      'type': type,
      'tags': '["tag"]',
      'time': 1790000000000,
    },
  };
  db.execute(
    'INSERT INTO "${_tables[file]}" (${row.keys.join(',')}) '
    'VALUES (${List.filled(row.length, '?').join(',')});',
    row.values.toList(),
  );
}

List<Map<String, Object?>> _rows(String path, String table) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return db
        .select('SELECT rowid, * FROM "$table" ORDER BY rowid;')
        .map((row) => Map<String, Object?>.from(row))
        .toList();
  } finally {
    db.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  final templates = <String, List<int>>{};
  var sequence = 0;

  setUpAll(() async {
    root = Directory.systemTemp.createTempSync('venerax-backup-types-');
    App.dataPath = root.path;
    App.cachePath = '${root.path}/cache';
    Directory(App.cachePath).createSync();
    App.isBackgroundTask = true;
    final comics = Directory('${root.path}/comics')..createSync();
    File('${root.path}/local_path').writeAsStringSync(comics.path);
    await AppTranslation.init();
    await appdata.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await HistoryManager().init();
    await LocalFavoritesManager().init();
    LocalFavoritesManager().createFolder('Reading');
    await App.readLater.init();
    await LocalManager().init();
    for (final name in _tables.keys) {
      final path = '${root.path}/empty-$name';
      final db = sqlite3.open('${root.path}/$name');
      try {
        db.execute('VACUUM INTO ?;', [path]);
      } finally {
        db.dispose();
      }
      templates[name] = File(path).readAsBytesSync();
    }
  });

  tearDownAll(() {
    HistoryManager().close();
    LocalFavoritesManager().close();
    App.readLater.close();
    LocalManager().close();
    JsEngine().dispose();
    SourcePlatformResolver.onLegacyKeyLearned = null;
    root.deleteSync(recursive: true);
  });

  File backup({
    int? type,
    Map<int, String>? mapping,
    bool includeMap = true,
    bool rejectTypeWrites = false,
    bool mixedSources = false,
    bool emptyHistory = false,
    bool corruptHistoryIndex = false,
    String? collisionStore,
    String? corruptStore,
    String id = 'incoming',
    Map<String, Object?> settings = const {},
  }) {
    final archive = Archive();
    final incomingType = type ?? _source.hashCode;
    void entry(String name, List<int> bytes) =>
        archive.addFile(ArchiveFile(name, bytes.length, bytes));
    for (final item in _tables.entries) {
      final file = File('${root.path}/incoming-${sequence++}-${item.key}')
        ..writeAsBytesSync(templates[item.key]!);
      final db = sqlite3.open(file.path);
      var pageOffset = 0;
      try {
        _insert(db, item.key, incomingType, id: id);
        db.execute('UPDATE "${item.value}" SET rowid = 42;');
        if (mixedSources) {
          _insert(db, item.key, 0, id: id);
          _insert(db, item.key, -401, id: id);
        }
        if (collisionStore == item.key) {
          _insert(db, item.key, _source.hashCode, id: id);
        }
        if (rejectTypeWrites) {
          final column = item.key == 'local.db' ? 'comic_type' : 'type';
          // Detect redundant writes without pretending to reproduce #398's DB.
          db.execute(
            'CREATE TRIGGER reject_type_write BEFORE UPDATE OF '
            '$column ON "${item.value}" BEGIN '
            "SELECT RAISE(ABORT, 'unexpected source type write'); END;",
          );
        }
        if (corruptStore == item.key) {
          final page =
              db.select(
                    'SELECT rootpage FROM sqlite_master '
                    'WHERE name = ?;',
                    [item.value],
                  ).single[0]
                  as int;
          pageOffset =
              (page - 1) * (db.select('PRAGMA page_size;').single[0] as int);
        }
        if (corruptHistoryIndex && item.key == 'history.db') {
          final page =
              db
                      .select(
                        "SELECT rootpage FROM sqlite_master "
                        "WHERE name = 'sqlite_autoindex_history_1';",
                      )
                      .single[0]
                  as int;
          pageOffset =
              (page - 1) * (db.select('PRAGMA page_size;').single[0] as int);
        }
      } finally {
        db.dispose();
      }
      final bytes = file.readAsBytesSync();
      if (corruptStore == item.key ||
          (corruptHistoryIndex && item.key == 'history.db')) {
        bytes[pageOffset] = 0;
      }
      entry(item.key, emptyHistory && item.key == 'history.db' ? [] : bytes);
    }
    if (includeMap) {
      entry(
        'source_type_map.json',
        utf8.encode(
          jsonEncode({
            'types': (mapping ?? {incomingType: _source}).map(
              (key, value) => MapEntry(key.toString(), value),
            ),
          }),
        ),
      );
    }
    entry(
      'appdata.json',
      utf8.encode(
        jsonEncode({
          'settings': {'dataVersion': 100, ...settings},
          'searchHistory': [id],
        }),
      ),
    );
    return File('${root.path}/backup-${sequence++}.venera')
      ..writeAsBytesSync(ZipEncoder().encode(archive));
  }

  Map<String, Object?> snapshot() => {
    for (final item in _tables.entries)
      item.key: _rows('${root.path}/${item.key}', item.value),
    'settings': jsonDecode(jsonEncode(appdata.toJson())),
    'implicit': jsonDecode(jsonEncode(appdata.implicitData)),
  };

  Matcher failsIn(String store, [String? reason]) => throwsA(
    isA<BackupDatabaseException>().having(
      (e) => e.toString(),
      'safe database detail',
      allOf([
        contains('($store): '),
        if (reason != null) contains(reason),
        isNot(contains(root.path)),
        isNot(contains('UPDATE "')),
      ]),
    ),
  );

  setUp(() async {
    await importAppData(backup(type: 0, includeMap: false, id: 'device'));
  });

  test('manual and WebDAV backups exclude session and diagnostic files', () async {
    final files = [
      for (final name in [
        'session.json',
        'diagnostics/current.samples',
        'diagnostics/123.json',
        'diagnostics/123.trace.txt',
        'diagnostics/exports/123/temp/report.txt',
      ])
        File('${root.path}/$name')
          ..createSync(recursive: true)
          ..writeAsStringSync('private diagnostic data'),
    ];
    addTearDown(() {
      for (final file in files) {
        if (file.existsSync()) file.deleteSync();
      }
    });
    for (final sync in [false, true]) {
      final backup = await exportAppData(sync: sync, includeTranslations: false);
      final archive = ZipDecoder().decodeBytes(backup.readAsBytesSync());
      final names = archive.files.map((entry) => entry.name);
      expect(names, contains('appdata.json'));
      expect(names, isNot(contains('session.json')));
      expect(names.where((name) => name.startsWith('diagnostics')), isEmpty);
      expect(files.every((file) => file.existsSync()), isTrue);
    }
  });

  group('follow update mode backups', () {
    const modesKey = 'followUpdatesSourceModes';
    const script =
        '''
class BackupFollowFixture extends ComicSource {
  name = "Backup follow fixture";
  key = "$_source";
  version = "1.0.0";
  minAppVersion = "0.0.0";
  search = {};
  comic = {
    async loadInfo(id) {
      return new ComicDetails({title: "Book", cover: "", tags: {},
        chapters: {"1": "One"}});
    },
  };
}
''';
    late Object? previousModes;
    late String previousSkip;
    late File sourceFile;

    setUp(() async {
      previousModes = appdata.settings[modesKey];
      previousSkip = appdata.settings['disableSyncFields'] as String;
      appdata.settings[modesKey] = <String, dynamic>{};
      appdata.settings['disableSyncFields'] = '';
      sourceFile = File('${root.path}/comic_source/follow-fixture.js');
      addTearDown(() async {
        SingleInstanceCookieJar.instance?.dispose();
        SingleInstanceCookieJar.instance = null;
        final cookieFile = File('${root.path}/cookie.db');
        if (cookieFile.existsSync()) cookieFile.deleteSync();
        appdata.settings[modesKey] = previousModes;
        appdata.settings['disableSyncFields'] = previousSkip;
        if (sourceFile.existsSync()) sourceFile.deleteSync();
        await ComicSourceManager().reload();
        await appdata.saveData(false);
      });
      SingleInstanceCookieJar('${root.path}/cookie.db');
      sourceFile.writeAsStringSync(script);
      await ComicSourceManager().reload();
      expect(ComicSource.find(_source)?.followUpdatesMode, 'date');
    });

    test(
      'full ZIP round trip restores source choices and healthy data',
      () async {
        const modes = {
          _source: 'chapter',
          'date-source': 'date',
          'uninstalled-source': 'chapter',
        };
        appdata.settings[modesKey] = modes;
        final before = {
          for (final item in _tables.entries)
            item.key: _rows('${root.path}/${item.key}', item.value),
        };
        final file = await exportAppData(
          sync: false,
          includeTranslations: false,
        );
        appdata.settings[modesKey] = {'local-only-source': 'chapter'};
        sourceFile.deleteSync();
        await ComicSourceManager().reload();

        await importAppData(file);

        expect(appdata.settings[modesKey], modes);
        expect(ComicSource.find(_source)?.followUpdatesMode, 'chapter');
        expect(ComicSource.find('uninstalled-source'), isNull);
        expect(
          HistoryManager().find('device', ComicType.local)!.chapterId,
          'chapter-device',
        );
        for (final item in _tables.entries) {
          expect(
            _rows('${root.path}/${item.key}', item.value),
            before[item.key],
          );
        }
      },
    );

    for (final keepLocalChoice in [false, true]) {
      test(
        'official-shaped missing-key ZIP ${keepLocalChoice ? 'keeps local chapter choice' : 'keeps default date choice'}',
        () async {
          if (keepLocalChoice) {
            appdata.settings[modesKey] = {_source: 'chapter'};
          }
          final fixture = ZipDecoder().decodeBytes(
            backup(includeMap: false).readAsBytesSync(),
          );
          // Match official archive paths/settings; DBs use current test schemas.
          final archive = Archive();
          for (final name in [
            'history.db',
            'local_favorite.db',
            'appdata.json',
          ]) {
            archive.addFile(fixture.findFile(name)!);
          }
          final cookies = File('${root.path}/cookie.db').readAsBytesSync();
          archive.addFile(ArchiveFile('cookie.db', cookies.length, cookies));
          final sourceBytes = utf8.encode(script);
          archive.addFile(
            ArchiveFile(
              'comic_source/follow-fixture.js',
              sourceBytes.length,
              sourceBytes,
            ),
          );
          final file = File('${root.path}/official-shaped.venera')
            ..writeAsBytesSync(ZipEncoder().encode(archive));
          sourceFile.deleteSync();
          await ComicSourceManager().reload();
          expect(ComicSource.find(_source), isNull);

          await importAppData(file);

          expect(
            ComicSource.find(_source)?.followUpdatesMode,
            keepLocalChoice ? 'chapter' : 'date',
          );
          expect(appdata.searchHistory, ['incoming']);
          expect(
            _rows('${root.path}/history.db', 'history').single['page'],
            17,
          );
          expect(
            _rows('${root.path}/local_favorite.db', 'Reading').single['name'],
            'Favorite',
          );
        },
      );
    }

    test(
      'follow-up exclusion omits sync modes and protects local choices',
      () async {
        const localModes = {_source: 'chapter'};
        appdata.settings[modesKey] = localModes;
        appdata.settings['disableSyncFields'] = '@followUpdates';
        for (final sync in [true, false]) {
          final file = await exportAppData(
            sync: sync,
            includeTranslations: false,
          );
          final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
          final data = jsonDecode(
            utf8.decode(archive.findFile('appdata.json')!.content),
          );
          final settings = data['settings'] as Map;
          expect(settings.containsKey(modesKey), !sync);
          if (!sync) expect(settings[modesKey], localModes);
        }

        await importAppData(
          backup(
            settings: {
              modesKey: {_source: 'date'},
            },
          ),
        );
        expect(appdata.settings[modesKey], localModes);
        expect(ComicSource.find(_source)?.followUpdatesMode, 'chapter');
        expect(appdata.searchHistory, ['incoming']);
      },
    );

    for (final invalid in <Object?>[
      null,
      'chapter',
      ['chapter'],
      42,
    ]) {
      test(
        'invalid modes ${invalid.runtimeType} do not block ZIP import',
        () async {
          appdata.settings[modesKey] = {_source: 'chapter'};
          await importAppData(backup(settings: {modesKey: invalid}));
          expect(ComicSource.find(_source)?.followUpdatesMode, 'date');
          expect(appdata.searchHistory, ['incoming']);
          expect(
            _rows('${root.path}/history.db', 'history').single['page'],
            17,
          );
          expect(
            _rows('${root.path}/local_favorite.db', 'Reading').single['name'],
            'Favorite',
          );
        },
      );
    }

    test(
      'unknown mode falls back to date and an empty map resets choices',
      () async {
        await importAppData(
          backup(
            settings: {
              modesKey: {_source: 'auto', 'uninstalled-source': 'chapter'},
            },
          ),
        );
        expect(ComicSource.find(_source)?.followUpdatesMode, 'date');
        expect(
          (appdata.settings[modesKey] as Map)['uninstalled-source'],
          'chapter',
        );
        expect(ComicSource.find('uninstalled-source'), isNull);

        appdata.settings[modesKey] = {_source: 'chapter'};
        await importAppData(backup(settings: {modesKey: <String, dynamic>{}}));
        expect(appdata.settings[modesKey], isEmpty);
        expect(ComicSource.find(_source)?.followUpdatesMode, 'date');
      },
    );
  });

  test(
    'identity mappings preserve every field without type writes, twice',
    () async {
      final file = backup(rejectTypeWrites: true, mixedSources: true);
      final original = file.readAsBytesSync();
      final archive = ZipDecoder().decodeBytes(original);
      final expected = <String, Object?>{};
      for (final item in _tables.entries) {
        final fixture = File('${root.path}/expected-${item.key}')
          ..writeAsBytesSync(archive.findFile(item.key)!.content);
        expected[item.key] = _rows(fixture.path, item.value);
      }
      for (var attempt = 0; attempt < 2; attempt++) {
        final callbackResource = ReceivePort();
        try {
          await importAppData(
            file,
            onProgress: (phase, message, bytes) {
              callbackResource.sendPort.send(phase.name);
            },
          );
        } finally {
          callbackResource.close();
        }
        for (final item in _tables.entries) {
          expect(
            _rows('${root.path}/${item.key}', item.value),
            expected[item.key],
          );
        }
        expect(appdata.searchHistory, ['incoming']);
        expect(file.readAsBytesSync(), original);
        expect(
          HistoryManager()
              .find('incoming', ComicType(_source.hashCode))!
              .chapterId,
          'chapter-incoming',
        );
      }
    },
  );

  test('legacy type conversion preserves all other values', () async {
    const oldType = -398;
    final file = backup(type: oldType);
    final archive = ZipDecoder().decodeBytes(file.readAsBytesSync());
    await importAppData(file);
    for (final item in _tables.entries) {
      final fixture = File('${root.path}/legacy-${item.key}')
        ..writeAsBytesSync(archive.findFile(item.key)!.content);
      final expected = _rows(fixture.path, item.value);
      expected.single[item.key == 'local.db' ? 'comic_type' : 'type'] =
          _source.hashCode;
      expect(_rows('${root.path}/${item.key}', item.value), expected);
    }
    expect(
      HistoryManager().find('incoming', ComicType(_source.hashCode))!.chapterId,
      'chapter-incoming',
    );
  });

  for (final includeMap in [false, true]) {
    test(
      'healthy backups preserve types with ${includeMap ? 'empty' : 'no'} map',
      () async {
        await importAppData(
          backup(type: -399, includeMap: includeMap, mapping: {}),
        );
        for (final item in _tables.entries) {
          final row = _rows('${root.path}/${item.key}', item.value).single;
          expect(row[item.key == 'local.db' ? 'comic_type' : 'type'], -399);
        }
      },
    );
  }

  test(
    'exports include committed WAL rows even when a reader blocks checkpoint',
    () async {
      final readers = <Database>[];
      final writers = <Database>[];
      try {
        for (final item in _tables.entries) {
          final reader = sqlite3.open('${root.path}/${item.key}');
          readers.add(reader);
          reader.execute('BEGIN;');
          reader.select('SELECT * FROM "${item.value}";');
          final writer = sqlite3.open('${root.path}/${item.key}');
          writers.add(writer);
          _insert(writer, item.key, _source.hashCode, id: 'latest');
        }
        final expected = snapshot();
        final exported = await exportAppData(includeTranslations: false);
        final archive = ZipDecoder().decodeBytes(exported.readAsBytesSync());
        for (final item in _tables.entries) {
          final file = File('${root.path}/exported-${item.key}')
            ..writeAsBytesSync(archive.findFile(item.key)!.content);
          expect(_rows(file.path, item.value), expected[item.key]);
        }
        expect(
          Directory(App.cachePath).listSync().whereType<Directory>(),
          isEmpty,
        );
        expect(snapshot(), expected);
      } finally {
        for (final reader in readers) {
          reader.execute('ROLLBACK;');
          reader.dispose();
        }
        for (final writer in writers) {
          writer.dispose();
        }
      }
    },
  );

  test(
    'snapshot remains consistent while another connection keeps writing',
    () async {
      final path = '${root.path}/concurrent.db';
      final db = sqlite3.open(path);
      db.execute('PRAGMA journal_mode = WAL;');
      db.execute('CREATE TABLE pairs (value INTEGER, padding BLOB);');
      db.execute(
        'INSERT INTO pairs(rowid, value, padding) VALUES '
        '(11, 0, zeroblob(2000000)), (93, 0, zeroblob(2000000));',
      );
      final ready = ReceivePort();
      final done = ReceivePort();
      await Isolate.spawn((List<Object> args) async {
        final writer = sqlite3.open(args[0] as String);
        try {
          for (var value = 1; value <= 30; value++) {
            writer.execute('UPDATE pairs SET value = ?;', [value]);
            if (value == 1) (args[1] as SendPort).send(true);
            await Future<void>.delayed(const Duration(milliseconds: 5));
          }
          (args[2] as SendPort).send(null);
        } catch (e) {
          (args[1] as SendPort).send(false);
          (args[2] as SendPort).send(e.toString());
        } finally {
          writer.dispose();
        }
      }, <Object>[path, ready.sendPort, done.sendPort]);
      try {
        expect(await ready.first, isTrue);
        final snapshotPath = '${root.path}/concurrent-snapshot.db';
        await writeDatabaseSnapshot(path, snapshotPath);
        final snapshot = sqlite3.open(snapshotPath, mode: OpenMode.readOnly);
        try {
          final rows = snapshot.select(
            'SELECT rowid, value FROM pairs ORDER BY rowid;',
          );
          expect(rows.map((row) => row['rowid']), [11, 93]);
          expect(rows.map((row) => row['value']).toSet(), hasLength(1));
          expect(rows.first['value'], greaterThanOrEqualTo(1));
          expect(snapshot.select('PRAGMA integrity_check;').single[0], 'ok');
        } finally {
          snapshot.dispose();
        }
        expect(await done.first, isNull);
        expect(db.select('SELECT DISTINCT value FROM pairs;').single[0], 30);
      } finally {
        ready.close();
        done.close();
        db.dispose();
      }
    },
  );

  test(
    'an empty database file is rejected without replacing local data',
    () async {
      final before = snapshot();
      await expectLater(
        importAppData(backup(emptyHistory: true, includeMap: false)),
        failsIn('history.db', 'Database file is empty'),
      );
      expect(snapshot(), before);
    },
  );

  test(
    'skipping identity updates does not admit a corrupt history index',
    () async {
      final before = snapshot();
      await expectLater(
        importAppData(backup(corruptHistoryIndex: true)),
        failsIn('history.db'),
      );
      expect(snapshot(), before);
    },
  );

  for (final content in ['', 'invalid database']) {
    test(
      'damaged translation-only backup preserves local state ($content)',
      () async {
        final before = snapshot();
        final archive = Archive();
        for (final entry in {
          translationExportMarker: '{}',
          'image_translation.db': content,
          'image_translation_prefs.json': jsonEncode({
            ImageTranslationService.syncedPrefKeys.first: {
              'incoming-comic': true,
            },
          }),
        }.entries) {
          final bytes = utf8.encode(entry.value);
          archive.addFile(ArchiveFile(entry.key, bytes.length, bytes));
        }
        final file = File('${root.path}/translations-${sequence++}.venera')
          ..writeAsBytesSync(ZipEncoder().encode(archive));
        await expectLater(importAppData(file), failsIn('image_translation.db'));
        expect(snapshot(), before);
      },
    );
  }

  test(
    'a damaged extra store aborts export and removes temporary output',
    () async {
      // Earlier imports may still be deleting their own temporary directories.
      final originalCachePath = App.cachePath;
      final cache = root.createTempSync('export-failure-');
      App.cachePath = cache.path;
      addTearDown(() {
        App.cachePath = originalCachePath;
        cache.deleteSync(recursive: true);
      });
      final existingBackup = File('${cache.path}/existing.venera')
        ..writeAsStringSync('existing backup');
      final before = snapshot();
      final oldFiles = Directory(
        App.cachePath,
      ).listSync().map((file) => file.path).toSet();
      final cookie = File('${root.path}/cookie.db')
        ..writeAsStringSync('invalid database');
      try {
        await expectLater(
          exportAppData(includeTranslations: false),
          failsIn('cookie.db', 'Database is damaged or unsupported'),
        );
        expect(snapshot(), before);
        expect(
          Directory(App.cachePath).listSync().map((file) => file.path).toSet(),
          oldFiles,
        );
        expect(existingBackup.readAsStringSync(), 'existing backup');
        expect(cookie.readAsStringSync(), 'invalid database');
      } finally {
        cookie.deleteSync();
      }
    },
  );

  for (final store in _tables.keys) {
    test(
      'a type collision in $store preserves local data and source mapping',
      () async {
        const oldType = -400;
        SourcePlatformResolver.registerLegacyIntSourceKey(
          oldType,
          'device-source',
        );
        final before = snapshot();
        final file = backup(type: oldType, collisionStore: store);
        final original = file.readAsBytesSync();
        await expectLater(
          importAppData(file),
          failsIn(store, 'Conflicting record identifiers'),
        );
        expect(snapshot(), before);
        expect(
          SourcePlatformResolver.sourceKeyFromLegacyInt(oldType),
          'device-source',
        );
        expect(file.readAsBytesSync(), original);
      },
    );

    test(
      'corrupt $store is rejected before replacing any local store',
      () async {
        final before = snapshot();
        final file = backup(corruptStore: store, includeMap: false);
        final original = file.readAsBytesSync();
        await expectLater(importAppData(file), failsIn(store));
        expect(snapshot(), before);
        expect(file.readAsBytesSync(), original);
      },
    );
  }
}
