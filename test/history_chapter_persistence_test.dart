import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/reading_statistics.dart';
import 'package:venera/foundation/source_platform.dart';

const _type = ComicType(7);
const _imageFavoriteFix = 'image_favorites_cache_key_fix_v1';
final _readAt = DateTime(2026, 12, 8, 10);

Map<String, Object?> _row(
  String id, {
  int type = 7,
  int time = 1000,
  int ep = 3,
  int page = 17,
  int? group = 2,
  String? chapterId = 'chapter-B',
  int? hidden,
  String reads = '1,2,3',
}) => {
  'id': id,
  'type': type,
  'title': 'Title $id $type',
  'subtitle': 'Author $id',
  'cover': 'cover-$id.jpg',
  'time': time,
  'ep': ep,
  'page': page,
  'chapter_group': group,
  'chapter_id': chapterId,
  'readEpisode': reads,
  'max_page': 95,
  'hidden': hidden,
};

void _createDatabase(
  String path,
  List<Map<String, Object?>> rows, {
  bool includeChapterId = true,
  bool singleColumnKey = false,
}) {
  final db = sqlite3.open(path);
  try {
    db.execute('''
      CREATE TABLE history (
        id TEXT, title TEXT, subtitle TEXT, cover TEXT, time INT, type INT,
        ep INT, page INT, readEpisode TEXT, max_page INT,
        chapter_group INT, hidden INT,
        ${includeChapterId ? 'chapter_id TEXT,' : ''}
        PRIMARY KEY (${singleColumnKey ? 'id' : 'id, type'})
      );
    ''');
    for (final original in rows) {
      final row = Map<String, Object?>.from(original);
      if (!includeChapterId) row.remove('chapter_id');
      db.execute(
        'INSERT INTO history (${row.keys.join(',')}) '
        'VALUES (${List.filled(row.length, '?').join(',')});',
        row.values.toList(),
      );
    }
    final statistics = ReadingStatisticsStore(db)..ensureSchema();
    statistics.recordDuration(
      id: 'statistics-only',
      type: _type,
      title: 'Statistics title',
      subtitle: 'Statistics author',
      cover: 'statistics-cover.jpg',
      startedAt: _readAt,
      duration: const Duration(minutes: 5),
    );
  } finally {
    db.dispose();
  }
}

List<Map<String, Object?>> _rows(String path, {String table = 'history'}) {
  final db = sqlite3.open(path, mode: OpenMode.readOnly);
  try {
    return db
        .select('SELECT * FROM $table ORDER BY id, type;')
        .map((row) => Map<String, Object?>.from(row))
        .toList();
  } finally {
    db.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  late String originalDataPath;
  late String originalCachePath;
  late HistoryManager manager;
  HistoryManager? originalManager;
  late bool hadImageFavoriteFix;
  Object? originalImageFavoriteFix;

  setUp(() {
    originalDataPath = App.dataPath;
    originalCachePath = App.cachePath;
    originalManager = HistoryManager.cache;
    hadImageFavoriteFix = appdata.implicitData.containsKey(_imageFavoriteFix);
    originalImageFavoriteFix = appdata.implicitData[_imageFavoriteFix];
    directory = Directory.systemTemp.createTempSync('venerax-history-chapter-');
    App.dataPath = directory.path;
    App.cachePath = directory.path;
    appdata.implicitData[_imageFavoriteFix] = true;
    manager = HistoryManager.create();
    HistoryManager.cache = manager;
  });

  tearDown(() {
    manager.close();
    HistoryManager.cache = originalManager;
    App.dataPath = originalDataPath;
    App.cachePath = originalCachePath;
    if (hadImageFavoriteFix) {
      appdata.implicitData[_imageFavoriteFix] = originalImageFavoriteFix;
    } else {
      appdata.implicitData.remove(_imageFavoriteFix);
    }
    directory.deleteSync(recursive: true);
  });

  Future<void> reopen() async {
    manager.close();
    await manager.init();
  }

  test(
    'old healthy schema gains a nullable ID without changing saved data',
    () async {
      final path = '${directory.path}/history.db';
      _createDatabase(path, [
        _row('same', hidden: 1),
        _row('same', type: 8, ep: 4, page: 9, group: null, hidden: 0),
        _row('other', ep: 1, page: 2, group: null),
      ], includeChapterId: false);
      final before = _rows(path);
      expect(before.every((row) => !row.containsKey('chapter_id')), isTrue);
      final statistics = _rows(path, table: 'reading_statistics');
      final expected = [
        for (final row in before) {...row, 'chapter_id': null},
      ];

      for (var attempt = 0; attempt < 3; attempt++) {
        await manager.init();
        expect(_rows(path), expected);
        expect(_rows(path, table: 'reading_statistics'), statistics);
        expect(
          manager.getReadingStatistics(now: _readAt).total,
          const Duration(minutes: 5),
        );
        expect(manager.find('same', _type)!.chapterId, isNull);
        expect(manager.find('same', _type)!.page, 17);
        expect(manager.getAll().map((h) => '${h.type.value}:${h.id}').toSet(), {
          '7:other',
          '8:same',
        });
        expect(
          (await manager.getAllAsync()).every((h) => h.chapterId == null),
          isTrue,
        );
        manager.close();
      }
    },
  );

  test(
    'single-column primary key migration preserves chapter IDs and hidden rows',
    () async {
      final path = '${directory.path}/history.db';
      _createDatabase(path, [
        _row('hidden', chapterId: 'hidden-chapter', hidden: 1),
        _row('visible', type: 8, chapterId: '0', group: null, hidden: 0),
      ], singleColumnKey: true);
      final before = _rows(path);
      final statistics = _rows(path, table: 'reading_statistics');

      await manager.init();
      await reopen();

      expect(_rows(path), before);
      expect(_rows(path, table: 'reading_statistics'), statistics);
      expect(manager.find('hidden', _type)!.chapterId, 'hidden-chapter');
      expect(manager.getAll().single.chapterId, '0');
      final db = sqlite3.open(path, mode: OpenMode.readOnly);
      try {
        final columns = db.select('PRAGMA table_info(history);');
        expect(columns.firstWhere((row) => row['name'] == 'id')['pk'], 1);
        expect(columns.firstWhere((row) => row['name'] == 'type')['pk'], 2);
      } finally {
        db.dispose();
      }
      manager.addHistory(
        History.fromMap(_row('hidden', type: 8, chapterId: 'other-source')),
      );
      await reopen();
      expect(manager.find('hidden', _type)!.chapterId, 'hidden-chapter');
      expect(
        manager.find('hidden', const ComicType(8))!.chapterId,
        'other-source',
      );
      expect(manager.getAll().map((h) => h.type.value), everyElement(8));
    },
  );

  for (final legacyWins in [false, true]) {
    for (final winnerHasId in [false, true]) {
      test(
        'local type migration takes the whole newer position: legacy=$legacyWins ID=$winnerHasId',
        () async {
          final path = '${directory.path}/history.db';
          final legacyType = SourcePlatformResolver.localCanonicalKey.hashCode;
          expect(legacyType, isNot(ComicType.local.value));
          final legacy = _row(
            'local',
            type: legacyType,
            time: legacyWins ? 2000 : 1000,
            ep: 2,
            page: 23,
            group: 1,
            chapterId: legacyWins && !winnerHasId ? null : 'legacy-chapter',
            hidden: 1,
            reads: '1',
          );
          final current = _row(
            'local',
            type: ComicType.local.value,
            time: legacyWins ? 1000 : 2000,
            ep: 4,
            page: 47,
            group: 3,
            chapterId: !legacyWins && !winnerHasId ? null : 'current-chapter',
            hidden: legacyWins ? 1 : 0,
            reads: '2',
          );
          final other = _row('local', chapterId: 'different-source');
          _createDatabase(path, [legacy, current, other]);
          final statistics = _rows(path, table: 'reading_statistics');
          final expected =
              Map<String, Object?>.from(legacyWins ? legacy : current)
                ..['type'] = ComicType.local.value
                ..['hidden'] = legacyWins ? 1 : null
                ..remove('readEpisode');

          await manager.init();
          await reopen();

          final savedRows = _rows(path);
          expect(savedRows, hasLength(2));
          final saved = Map<String, Object?>.from(
            savedRows.singleWhere(
              (row) => row['type'] == ComicType.local.value,
            ),
          );
          expect((saved.remove('readEpisode') as String).split(',').toSet(), {
            '1',
            '2',
          });
          expect(saved, expected);
          expect(
            savedRows.singleWhere((row) => row['type'] == _type.value),
            other,
          );
          expect(manager.find('local', ComicType(legacyType)), isNull);
          expect(
            manager.find('local', ComicType.local)!.chapterId,
            expected['chapter_id'],
          );
          expect(
            manager.getAll().any((h) => h.type == ComicType.local),
            !legacyWins,
          );
          expect(_rows(path, table: 'reading_statistics'), statistics);
        },
      );
    }
  }

  test(
    'oldest single-key schema gains all optional fields without data loss',
    () async {
      final path = '${directory.path}/history.db';
      _createDatabase(
        path,
        [_row('old')],
        includeChapterId: false,
        singleColumnKey: true,
      );
      final old = sqlite3.open(path);
      old.execute('ALTER TABLE history DROP COLUMN chapter_group;');
      old.execute('ALTER TABLE history DROP COLUMN hidden;');
      old.dispose();
      final before = _rows(path);
      final statistics = _rows(path, table: 'reading_statistics');
      await manager.init();
      await reopen();
      expect(_rows(path), [
        for (final row in before)
          {...row, 'chapter_group': null, 'hidden': null, 'chapter_id': null},
      ]);
      expect(_rows(path, table: 'reading_statistics'), statistics);
      expect(manager.getAll().single.page, 17);
    },
  );

  for (final write in ['sync', 'async', 'hidden maintenance']) {
    test(
      '$write saves chapter ID and position together without changing other comics',
      () async {
        await manager.init();
        final path = '${directory.path}/history.db';
        manager.addHistory(
          History.fromMap(_row('target', chapterId: 'before')),
        );
        manager.addHistory(
          History.fromMap(_row('other', chapterId: 'untouched')),
        );
        manager.addHistory(
          History.fromMap(_row('target', type: 8, chapterId: 'other-source')),
        );
        final others = _rows(path)
            .where((row) => row['id'] != 'target' || row['type'] != _type.value)
            .toList();
        final hidden = write == 'hidden maintenance';
        if (hidden) manager.hide('target', _type);
        final updated = _row(
          'target',
          time: 3000,
          ep: 8,
          page: 43,
          group: write == 'async' ? null : 3,
          chapterId: write == 'sync' ? '0' : 'new-chapter',
          hidden: hidden ? 1 : null,
          reads: '1,8',
        );
        final history = History.fromMap(updated);

        if (hidden) {
          manager.updateHistoryKeepingVisibility(history);
        } else if (write == 'async') {
          await manager.addHistoryAsync(history);
        } else {
          manager.addHistory(history);
        }
        await reopen();

        final savedRows = _rows(path);
        expect(
          savedRows.singleWhere(
            (row) => row['id'] == 'target' && row['type'] == 7,
          ),
          updated,
        );
        expect(
          savedRows
              .where((row) => row['id'] != 'target' || row['type'] != 7)
              .toList(),
          others,
        );
        final saved = manager.find('target', _type)!;
        expect(
          (saved.chapterId, saved.ep, saved.group, saved.page),
          (updated['chapter_id'], 8, updated['chapter_group'], 43),
        );
        final listed = await manager.getAllAsync();
        expect(listed.any((h) => h.id == 'target' && h.type == _type), !hidden);
        if (!hidden) {
          expect(
            listed
                .singleWhere((h) => h.id == 'target' && h.type == _type)
                .chapterId,
            updated['chapter_id'],
          );
        }
      },
    );
  }

  test(
    'an old-client record clears a previous ID instead of mixing positions',
    () async {
      await manager.init();
      final path = '${directory.path}/history.db';
      manager.addHistory(
        History.fromMap(_row('target', chapterId: 'old-chapter')),
      );
      manager.addHistory(
        History.fromMap(_row('other', chapterId: 'untouched')),
      );
      final other = _rows(path).singleWhere((row) => row['id'] == 'other');
      final oldClient = _row(
        'target',
        time: 9000,
        ep: 6,
        page: 71,
        group: null,
        reads: '1,6',
      )..remove('chapter_id');

      await manager.addHistoryAsync(History.fromMap(oldClient));
      await reopen();

      final saved = manager.find('target', _type)!;
      expect(
        (saved.chapterId, saved.ep, saved.group, saved.page),
        (null, 6, null, 71),
      );
      final rows = _rows(path);
      expect(rows.singleWhere((row) => row['id'] == 'target'), {
        ...oldClient,
        'chapter_id': null,
      });
      expect(rows.singleWhere((row) => row['id'] == 'other'), other);
    },
  );

  for (final includeChapterId in [false, true]) {
    test(
      'restoreFrom preserves ${includeChapterId ? 'new' : 'old'} history and statistics on repeat restore',
      () async {
        final path = '${directory.path}/history.db';
        final sourcePath = '${directory.path}/backup.db';
        _createDatabase(sourcePath, [
          _row('restored-hidden', hidden: 1, chapterId: 'saved-hidden'),
          _row('restored-visible', type: 8, group: null, chapterId: '0'),
        ], includeChapterId: includeChapterId);
        final source = File(sourcePath);
        final originalBytes = source.readAsBytesSync();
        final expected = [
          for (final row in _rows(sourcePath))
            if (includeChapterId) row else {...row, 'chapter_id': null},
        ];
        final statistics = _rows(sourcePath, table: 'reading_statistics');
        await manager.init();
        manager.addHistory(History.fromMap(_row('replaced')));

        for (var attempt = 0; attempt < 2; attempt++) {
          await manager.restoreFrom(sourcePath);
          await reopen();

          expect(_rows(path), expected);
          expect(_rows(path, table: 'reading_statistics'), statistics);
          expect(
            manager.getReadingStatistics(now: _readAt).total,
            const Duration(minutes: 5),
          );
          expect(manager.find('replaced', _type), isNull);
          expect(
            manager.find('restored-hidden', _type)!.chapterId,
            includeChapterId ? 'saved-hidden' : null,
          );
          expect(manager.getAll().single.id, 'restored-visible');
          expect(
            manager.getAll().single.chapterId,
            includeChapterId ? '0' : null,
          );
          expect(source.readAsBytesSync(), originalBytes);
        }
      },
    );
  }
}
