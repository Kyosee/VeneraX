import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/background_follow_queue.dart';
import 'package:venera/foundation/chapter_follow_state.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/follow_updates.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/pages/comic_source_page.dart';
import 'package:venera/utils/translations.dart';

const _key = 'chapter_follow_test';
const _folder = 'Following';

ComicSource _source(LoadComicFunc load, {String key = _key}) => ComicSource(
  'Chapter test',
  key,
  null,
  null,
  null,
  null,
  const [],
  null,
  null,
  load,
  null,
  null,
  null,
  null,
  '',
  '',
  '1.0.0',
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  null,
  false,
  false,
  null,
  null,
);

ComicDetails _details(
  Object? chapters, {
  bool? complete = true,
  List<String>? ids,
  String? date,
}) => ComicDetails.fromJson({
  'comicId': 'book',
  'sourceKey': _key,
  'title': 'Book',
  'cover': '',
  'tags': <String, List<String>>{},
  'chapters': chapters,
  'chaptersComplete': complete,
  'chapterUpdateIds': ids,
  'updateTime': date,
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final originalPath = App.dataPath;
  final favorites = LocalFavoritesManager();
  final type = ComicType.fromKey(_key);
  late Directory directory;
  late ComicDetails details;
  late ComicSource source;
  var calls = 0;

  FavoriteItemWithUpdateInfo entry([String folder = _folder]) =>
      favorites.getComicsWithUpdatesInfo(folder).single;
  FavoriteItem saved([String folder = _folder]) =>
      favorites.getComic(folder, 'book', type);
  ChapterFollowState state([String folder = _folder]) =>
      ChapterFollowState.decode(saved(folder).followState)!;
  void add([String folder = _folder]) {
    favorites.addComic(
      folder,
      FavoriteItem(
        id: 'book',
        name: 'Book',
        coverPath: '',
        author: '',
        type: type,
        tags: [],
      ),
    );
  }

  Future<ComicUpdateResult> check() => updateComic(entry(), [_folder]);

  setUpAll(() async {
    await AppTranslation.init();
  });

  setUp(() async {
    directory = Directory.systemTemp.createTempSync('chapter-follow-');
    App.dataPath = directory.path;
    App.isBackgroundTask = true;
    await appdata.init();
    appdata.settings['language'] = 'en-US';
    appdata.settings['followUpdatesAllFolders'] = true;
    appdata.settings['moveFavoriteAfterRead'] = 'none';
    appdata.settings['followUpdatesSourceModes'] = <String, dynamic>{};
    await favorites.init();
    favorites.createFolder(_folder);
    favorites.prepareTableForFollowUpdates(_folder, false);
    add();
    calls = 0;
    details = _details({'1': 'Chapter 1'});
    source = _source((id) async {
      calls++;
      return Res(details);
    })..followUpdatesMode = 'chapter';
    ComicSourceManager().add(source);
  });

  tearDown(() async {
    ComicSourceManager().remove(_key);
    await appdata.saveData(false);
    await DatabaseGateway.instance.runExclusive(() async {
      favorites.close();
      directory.deleteSync(recursive: true);
    });
    App.dataPath = originalPath;
    App.isBackgroundTask = false;
  });

  for (final width in [390.0, 1100.0]) {
    testWidgets(
      'source mode can be changed without script settings at $width',
      (tester) async {
        tester.view.physicalSize = Size(width, 900);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        appdata.settings['followUpdatesSourceModes'] = <String, dynamic>{};
        expect(source.settings, isNull);
        await tester.pumpWidget(const MaterialApp(home: ComicSourcePage()));
        await tester.ensureVisible(find.text('Chapter test'));
        await tester.tap(find.text('Chapter test'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Update detection method'));
        expect(find.text('By update time'), findsOneWidget);
        await tester.tap(find.text('Update detection method'));
        await tester.pumpAndSettle();
        expect(find.text('Auto'), findsNothing);
        await tester.tap(find.text('By new chapters'));
        await tester.pumpAndSettle();
        expect(source.followUpdatesMode, 'chapter');
        expect(find.text('By new chapters'), findsOneWidget);
        await tester.tap(find.text('Update detection method'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('By update time'));
        await tester.pumpAndSettle();
        expect(source.followUpdatesMode, 'date');
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }

  test(
    'initial chapter check is silent and adds no UI or date state',
    () async {
      expect((await check()).updated, false);
      expect(state().known, {'1'});
      expect(saved().hasNewUpdate, false);
      expect(saved().lastUpdateTime, null);
      expect(saved().updateMarker, null);
      expect(calls, 1);
      final encoded = saved().followState;
      await check();
      expect(saved().followState, encoded);
    },
  );

  test(
    'JS declarations cannot override the App choice; optional IDs still work',
    () async {
      final engine = JsEngine();
      await engine.init();
      try {
        for (final mode in [null, 'chapter']) {
          final parsed = await ComicSourceParser().parse('''
class FollowFixture extends ComicSource {
  name = "Follow fixture";
  key = "follow_parser_fixture";
  version = "1.0.0";
  minAppVersion = "0.0.0";
  search = {};
  comic = {
    ${mode == null ? '' : 'followUpdatesMode: "chapter",'}
    async loadInfo(id) {
      return new ComicDetails({title: "Book", cover: "", tags: {},
        chapters: {"Season": {"1": "One"}}, chaptersComplete: true,
        chapterUpdateIds: ["season-id:1"]});
    },
  };
}
''', 'follow-fixture.js');
          expect(parsed.followUpdatesMode, 'date');
          final loaded = (await parsed.loadComicInfo!('book')).data;
          expect(loaded.chapterIdsForUpdates(), {'season-id:1'});
          expect(
            ComicDetails.fromJson(loaded.toJson()).chapterIdsForUpdates(),
            {'season-id:1'},
          );
        }
      } finally {
        engine.dispose();
      }
    },
  );

  test(
    'legacy catalogs work after a manual opt-in, without new JS fields',
    () async {
      appdata.settings['followUpdatesSourceModes'] = <String, dynamic>{};
      expect(source.followUpdatesMode, 'date');
      details = _details({'1': 'One'}, complete: null, date: '2026-12-01');
      expect((await check()).updated, true);
      favorites.markAsRead('book', type);
      details = _details(
        {'1': 'One', '2': 'Two'},
        complete: null,
        date: '2026-12-01',
      );
      expect((await check()).updated, false);
      source.followUpdatesMode = 'chapter';
      expect((await check()).updated, false);
      expect(state().known, {'1', '2'});
      details = ComicDetails.fromJson(
        _details(
          {'1': 'One', '2': 'Two'},
          complete: null,
          date: '2026-12-02',
        ).toJson(),
      );
      expect((await check()).updated, false);
      details = _details({
        '1': 'One',
        '2': 'Two',
        '3': 'Three',
      }, complete: null);
      expect((await check()).updated, true);
    },
  );

  test('App choices persist per source across reload and restore', () async {
    final other = _source(
      (id) async => Res(details),
      key: 'other_follow_source',
    );
    expect(other.followUpdatesMode, 'date');
    expect(source.followUpdatesMode, 'chapter');
    await appdata.saveData(false);
    appdata.settings['followUpdatesSourceModes'] = <String, dynamic>{};
    expect(source.followUpdatesMode, 'date');
    await appdata.doInit();
    final reloaded = _source((id) async => Res(details));
    expect(reloaded.followUpdatesMode, 'chapter');
    expect(other.followUpdatesMode, 'date');
    other.followUpdatesMode = 'chapter';
    reloaded.followUpdatesMode = 'date';
    expect(source.followUpdatesMode, 'date');
    expect(other.followUpdatesMode, 'chapter');
    expect(() => source.followUpdatesMode = 'auto', throwsArgumentError);
  });

  test(
    'an explicit incomplete catalog stays incomplete after serialization',
    () {
      final partial = _details({'1': 'One'}, complete: false);
      final restored = ComicDetails.fromJson(partial.toJson());
      expect(restored.chaptersComplete, false);
      expect(restored.chapterIdsForUpdates, throwsFormatException);
    },
  );

  test(
    'a choice changed while the result waits to commit takes effect',
    () async {
      await check();
      details = _details({'1': 'One', '2': 'Two'}, date: '2026-12-01');
      final switched = Completer<void>();
      ComicSourceManager().remove(_key);
      ComicSourceManager().add(
        _source((id) async {
          // The DB queue yields an event turn after this response is delivered.
          Timer.run(() {
            source.followUpdatesMode = 'date';
            switched.complete();
          });
          return Res(details);
        }),
      );
      final result = await check();
      await switched.future;
      expect(result.updated, false);
      expect(result.errorMessage, isNull);
      expect(state().mode, 'date');
      expect(state().known, {'1'});
      expect(saved().hasNewUpdate, false);
    },
  );

  test(
    'new chapters alert once; reorder, rename, removal and return do not',
    () async {
      await check();
      details = _details({'2': 'New chapter', '1': 'Renamed'});
      expect((await check()).updated, true);
      final marker = saved().updateMarker;
      favorites.markAsRead('book', type);
      details = _details({'2': 'New chapter'});
      expect((await check()).updated, false);
      details = _details({'1': 'Renamed again', '2': 'New chapter'});
      expect((await check()).updated, false);
      expect(saved().hasNewUpdate, false);
      expect(state().known, {'1', '2'});
      expect(saved().updateMarker, marker);
    },
  );

  test(
    'all groups participate, including newly added seasons and languages',
    () async {
      details = _details({
        'Season one': {'a': '1'},
      });
      await check();
      details = _details({
        'Renamed season': {'a': 'Renamed 1'},
        'Extras': {'b': 'Extra'},
        'English': {'en-a': '1'},
      });
      expect((await check()).updated, true);
      favorites.markAsRead('book', type);
      details = _details({
        'English': {'en-a': '1'},
        'Season one': {'a': '1'},
      });
      expect((await check()).updated, false);
      details = _details({
        'English': {'en-a': '1'},
        'Season one': {'a': '1'},
        'Extras': {'b': 'Extra'},
      });
      expect((await check()).updated, false);
      expect(saved().hasNewUpdate, false);
    },
  );

  test(
    'duplicate group IDs fail unless separate stable identities are supplied',
    () async {
      details = _details({
        'Chinese': {'1': '1'},
        'English': {'1': '1'},
      });
      expect((await check()).errorMessage, isNotNull);
      expect(saved().followState, null);
      details = _details(
        details.chapters!.toJson(),
        ids: ['["zh","1"]', '["en","1"]'],
      );
      expect((await check()).errorMessage, null);
      details = _details(
        {
          'Chinese': {'1': '1'},
          'English': {'1': '1', '2': '2'},
        },
        ids: ['["zh","1"]', '["en","1"]', '["en","2"]'],
      );
      expect((await check()).updated, true);
      expect(details.chapters!.getGroup('English').keys, ['1', '2']);
    },
  );

  test(
    'invalid catalogs preserve successful state and never fall back to dates',
    () async {
      await check();
      final before = saved();
      for (final invalid in [
        _details(null, date: '2026-12-01'),
        _details({}, date: '2026-12-01'),
        _details({'1': '1', '2': '2'}, complete: false, date: '2026-12-01'),
        _details({'1': '1'}, ids: ['']),
        _details({'1': '1'}, ids: ['one', 'extra']),
      ]) {
        details = invalid;
        expect((await check()).errorMessage, isNotNull);
        expect(saved().followState, before.followState);
        expect(saved().lastCheckTime, before.lastCheckTime);
        expect(saved().updateMarker, before.updateMarker);
        expect(entry().lastFailedCheckTime, isNotNull);
      }
      details = _details({'1': '1', '2': '2'});
      expect((await check()).updated, true);
    },
  );

  test(
    'legacy date mode stays date; switching is silent and preserves unread',
    () async {
      source.followUpdatesMode = 'date';
      details = _details({'1': '1'}, date: '2026-11-01');
      expect((await check()).updated, true);
      final dateMarker = saved().updateMarker;
      source.followUpdatesMode = 'chapter';
      details = _details({'1': '1', '2': '2'}, date: '2026-12-01');
      expect((await check()).updated, false);
      expect(saved().hasNewUpdate, true);
      expect(saved().updateMarker, dateMarker);
      favorites.markAsRead('book', type);
      details = _details({'1': '1', '2': '2', '3': '3'});
      expect((await check()).updated, true);
      source.followUpdatesMode = 'date';
      details = _details({'1': '1'}, date: '2026-12-02');
      expect((await check()).updated, false);
      expect(saved().hasNewUpdate, true);
      source.followUpdatesMode = 'chapter';
      details = _details({'1': '1', '2': '2', '3': '3', '4': '4'});
      expect((await check()).updated, false);
      expect(state().updates.difference(state().read), {'3'});
    },
  );

  test(
    'date-only checks ignore chapters and do not require complete catalogs',
    () async {
      source.followUpdatesMode = 'date';
      details = _details(null, complete: false, date: '2026-12-01');
      expect((await check()).updated, true);
      favorites.markAsRead('book', type);
      details = _details({'2': '2'}, complete: false, date: '2026-12-01');
      expect((await check()).updated, false);
      expect(saved().followState, null);
    },
  );

  test(
    'stale callers compare current DB state across duplicate folders',
    () async {
      favorites.createFolder('Second');
      favorites.prepareTableForFollowUpdates('Second', false);
      add('Second');
      final stale = entry();
      await updateComic(stale, [_folder, 'Second']);
      details = _details({'1': '1', '2': '2'});
      expect((await updateComic(stale, [_folder, 'Second'])).updated, true);
      favorites.markAsRead('book', type);
      expect((await updateComic(stale, [_folder, 'Second'])).updated, false);
      expect(saved().hasNewUpdate, false);
      expect(saved('Second').hasNewUpdate, false);
    },
  );

  test('cancelled chapter response never changes state', () async {
    await check();
    final before = saved().followState;
    final response = Completer<Res<ComicDetails>>();
    ComicSourceManager().remove(_key);
    ComicSourceManager().add(
      _source((id) => response.future)..followUpdatesMode = 'chapter',
    );
    var cancelled = false;
    final pending = updateComic(entry(), [
      _folder,
    ], shouldCancel: () => cancelled);
    cancelled = true;
    response.complete(Res(_details({'1': '1', '2': '2'})));
    expect((await pending).updated, false);
    expect(saved().followState, before);
  });

  test('JSON export and all copy/move paths preserve chapter state', () async {
    await check();
    details = _details({'1': '1', '2': '2'});
    await check();
    final original = saved();
    final json = jsonDecode(favorites.folderToJson(_folder)) as Map;
    final exported = FavoriteItem.fromJson(
      Map<String, dynamic>.from(json['comics'][0]),
    );
    expect(exported.followState, original.followState);
    expect(exported.lastUpdateEvent, original.lastUpdateEvent);
    expect(
      FavoriteItemWithFolderInfo(original, _folder).followState,
      original.followState,
    );
    for (final name in [
      'Copy',
      'Move',
      'Single',
      'Aggregate',
      'Aggregate move',
    ]) {
      favorites.createFolder(name);
    }
    favorites.batchCopyFavorites(_folder, 'Copy', [entry()]);
    favorites.batchMoveFavorites('Copy', 'Move', [entry('Copy')]);
    favorites.moveFavorite('Move', 'Single', 'book', type);
    favorites.batchCopyFavoritesToFolder('Aggregate', [entry()]);
    favorites.batchMoveFavoritesToFolder(
      'Aggregate move',
      [entry('Aggregate')],
      fromFolders: ['Aggregate'],
    );
    for (final name in ['Single', 'Aggregate move']) {
      expect(state(name).known, {'1', '2'});
      expect(saved(name).hasNewUpdate, true);
      expect(saved(name).lastUpdateEvent, original.lastUpdateEvent);
    }
  });

  test(
    'reading with favorite reordering and clearing a folder acknowledge chapters',
    () async {
      await check();
      details = _details({'1': '1', '2': '2'});
      await check();
      appdata.settings['moveFavoriteAfterRead'] = 'start';
      favorites.onRead('book', type);
      expect(state().hasUnread, false);
      expect(state().read, {'1', '2'});
      details = _details({'1': '1', '2': '2', '3': '3'});
      await check();
      favorites.prepareTableForFollowUpdates(_folder);
      expect(state().hasUnread, false);
      expect(state().read, {'1', '2', '3'});
    },
  );

  test(
    'restart recovers true discoveries but not initialization or reads',
    () async {
      final path = '${directory.path}/queue.json';
      final key = entry().identityKey;
      Map<String, String?> markers() => {key: saved().updateMarker};
      var queue = BackgroundFollowQueue(path)..reconcile(markers());
      queue.takeBatch({key}, markers());
      await check();
      queue = BackgroundFollowQueue(path)..reconcile(markers());
      expect(queue.pending, isEmpty);
      queue.takeBatch({key}, markers());
      details = _details({'1': '1', '2': '2'});
      await check();
      favorites.markAsRead('book', type);
      queue = BackgroundFollowQueue(path)..reconcile(markers());
      expect(queue.pending, {key});
      queue.acknowledge({key});
      queue.takeBatch({key}, markers());
      source.followUpdatesMode = 'date';
      details = _details(null, date: '2026-12-03');
      await check();
      queue = BackgroundFollowQueue(path)..reconcile(markers());
      expect(queue.pending, isEmpty);
    },
  );

  test('restart recovers discoveries across divergent folder clocks', () async {
    await check();
    final futureEvent = DateTime.now()
        .add(const Duration(days: 1))
        .millisecondsSinceEpoch;
    final other = saved()
      ..followState = ChapterFollowState(
        mode: 'chapter',
        known: {'1', '2'},
        read: {},
        dateUnread: false,
      ).encode()
      ..lastUpdateEvent = futureEvent;
    favorites.createFolder('Second');
    favorites.addComic('Second', other);
    final key = entry().identityKey;
    Map<String, String?> markers() => {
      key: favorites
          .getComicsWithUpdatesInfoIn([_folder, 'Second'])
          .single
          .updateMarker,
    };
    final path = '${directory.path}/divergent-queue.json';
    var queue = BackgroundFollowQueue(path)..reconcile(markers());
    queue.takeBatch({key}, markers());
    details = _details({'1': '1', '2': '2'});
    expect((await updateComic(entry(), [_folder, 'Second'])).updated, true);
    // Recover after the DB commit without recording queue completion.
    queue = BackgroundFollowQueue(path)..reconcile(markers());
    expect(queue.pending, {key});
    expect(saved().lastUpdateEvent, greaterThan(futureEvent));
  });

  test('a failed folder write rolls back every copy of the comic', () async {
    favorites.createFolder('Second');
    favorites.prepareTableForFollowUpdates('Second', false);
    add('Second');
    await updateComic(entry(), [_folder, 'Second']);
    final before = saved().followState;
    final db = sqlite3.open('${directory.path}/local_favorite.db');
    try {
      db.execute(
        '''create trigger fail_follow before update of follow_state on "Second"
        begin select raise(abort, 'test write failure'); end''',
      );
      expect(
        () => favorites.applyFollowChecks(
          [_folder, 'Second'],
          saved(),
          mode: 'chapter',
          chapters: {'1', '2'},
        ),
        throwsA(isA<SqliteException>()),
      );
      expect(saved().followState, before);
      expect(saved('Second').followState, before);
      expect(saved().updateMarker, null);
    } finally {
      db.dispose();
    }
  });

  test('long catalogs skip state rewrites and stay out of list queries', () {
    final chapters = {for (var i = 0; i < 1000; i++) 'chapter-$i'};
    for (var i = 0; i < 100; i++) {
      favorites.addComic(
        _folder,
        FavoriteItem(
          id: 'large-$i',
          name: 'Book $i',
          coverPath: '',
          author: '',
          type: type,
          tags: [],
        ),
      );
    }
    final before = utf8.encode(favorites.folderToJson(_folder));
    final watch = Stopwatch()..start();
    for (var i = 0; i < 100; i++) {
      favorites.applyFollowCheck(
        _folder,
        'large-$i',
        type,
        mode: 'chapter',
        chapters: chapters,
      );
    }
    final initUs = watch.elapsedMicroseconds;
    final db = sqlite3.open('${directory.path}/local_favorite.db');
    try {
      db.execute('create table chapter_state_writes (n int)');
      db.execute(
        '''create trigger count_follow after update of follow_state on "$_folder"
        begin insert into chapter_state_writes values (1); end''',
      );
      watch.reset();
      for (var i = 0; i < 100; i++) {
        expect(
          favorites.applyFollowCheck(
            _folder,
            'large-$i',
            type,
            mode: 'chapter',
            chapters: chapters,
          ),
          false,
        );
      }
      final repeatUs = watch.elapsedMicroseconds;
      expect(
        db.select('select count(*) as n from chapter_state_writes').single['n'],
        0,
      );
      watch.reset();
      final listed = favorites.getComicsWithUpdatesInfoIn([_folder]);
      final listUs = watch.elapsedMicroseconds;
      expect(listed.length, 101);
      expect(listed.every((e) => e.followState == null), true);
      final after = utf8.encode(favorites.folderToJson(_folder));
      // Synthetic store measurements, excluding source/network and UI work.
      // ignore: avoid_print
      print(
        '100 books x 1000 chapters: init=${initUs}us repeat=${repeatUs}us '
        'list=${listUs}us JSON=${before.length}->${after.length} bytes '
        'gzip=${gzip.encode(before).length}->${gzip.encode(after).length} bytes',
      );
    } finally {
      db.dispose();
    }
  });

  test(
    'switching to dates waits for the first valid date without alerting',
    () async {
      await check();
      source.followUpdatesMode = 'date';
      details = _details(null);
      expect((await check()).updated, false);
      expect(state().mode, 'chapter');
      details = _details(null, date: '2026-12-02');
      expect((await check()).updated, false);
      expect(state().mode, 'date');
      expect(saved().hasNewUpdate, false);
      expect(saved().updateMarker, null);
      details = _details(null, date: '2026-12-03');
      expect((await check()).updated, true);
    },
  );

  test('chapter discoveries preserve the date unread timestamp', () async {
    source.followUpdatesMode = 'date';
    details = _details(null, date: '2026-12-01');
    await check();
    final dateTimestamp = saved().flagUpdateTime;
    source.followUpdatesMode = 'chapter';
    details = _details({'1': '1'});
    await check();
    details = _details({'1': '1', '2': '2'});
    expect((await check()).updated, true);
    expect(saved().flagUpdateTime, dateTimestamp);
  });

  test(
    'damaged imported chapter state keeps the badge and can be read',
    () async {
      final item = saved()
        ..followState = '{"mode":"chapter"}'
        ..hasNewUpdate = true;
      favorites.createFolder('Damaged import');
      favorites.addComic(
        'Damaged import',
        FavoriteItem.fromJson(item.toJson()),
      );
      expect(
        (await updateComic(entry('Damaged import'), [
          'Damaged import',
        ])).updated,
        false,
      );
      expect(saved('Damaged import').hasNewUpdate, true);
      favorites.markAsRead('book', type);
      expect(saved('Damaged import').hasNewUpdate, false);
      expect(state('Damaged import').read, {'1'});
    },
  );

  test(
    'empty or inconsistent imported catalogs reinitialize silently',
    () async {
      for (final invalid in [
        ChapterFollowState(
          mode: 'chapter',
          known: {},
          read: {},
          dateUnread: false,
        ),
        ChapterFollowState(
          mode: 'chapter',
          known: {'1'},
          read: {},
          updates: {'2'},
          dateUnread: false,
        ),
        ChapterFollowState(
          mode: 'chapter',
          known: {'1'},
          read: {'2'},
          dateUnread: false,
        ),
      ]) {
        const folder = 'Invalid catalog';
        favorites.createFolder(folder);
        favorites.addComic(folder, saved()..followState = invalid.encode());
        expect((await updateComic(entry(folder), [folder])).updated, false);
        expect(saved(folder).hasNewUpdate, false);
        expect(state(folder).known, {'1'});
        favorites.deleteFolder(folder);
      }
    },
  );

  test('legacy notification queue compares old dates during migration', () {
    final path = '${directory.path}/legacy-queue.json';
    File(path).writeAsStringSync(
      jsonEncode({
        'order': ['a', 'b'],
        'pending': [],
        'inFlight': {'a': '2026-12-01', 'b': '2026-12-01'},
      }),
    );
    final queue = BackgroundFollowQueue(path)
      ..reconcile(
        {'a': null, 'b': '100'},
        legacyUpdateTimes: {'a': '2026-12-01', 'b': '2026-12-02'},
      );
    expect(queue.pending, {'b'});
    expect(jsonDecode(File(path).readAsStringSync())['version'], 2);
  });
}
