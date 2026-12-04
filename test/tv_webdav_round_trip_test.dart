import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/init.dart' show deferredInitCompleter;
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/tv_sync.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/utils/data.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

import 'fixtures/webdav_fixture.dart';

const _id = 'shared-42';

Future<FavoriteItem> _installComic(String key) async {
  final source = await ComicSourceParser().createAndParse('''
class FixtureSource extends ComicSource {
  name = "$key";
  key = "$key";
  version = "1.0.0";
  minAppVersion = "0.0.0";
  comic = {};
  search = {};
}''', '$key.js');
  expect(ComicSourceManager().add(source), isTrue);
  return FavoriteItem(
    id: _id,
    type: ComicType.fromKey(key),
    name: 'Title $key',
    author: 'Author $key',
    coverPath: '/cover/$key',
    tags: ['tag,$key', '漫画'],
    authors: ['Author $key', 'Artist $key'],
    status: 'complete',
    updateTimeMeta: '2026-10-31',
    extraMeta: {'edition': key, 'language': 'ja'},
    favoriteTime: DateTime.utc(2026, 10, 31),
  );
}

History _progress(FavoriteItem comic, int group, int page) => History.fromMap({
  'id': comic.id,
  'type': comic.type.value,
  'title': comic.name,
  'subtitle': comic.author,
  'cover': comic.coverPath,
  'time': 1767225600000 + group,
  'chapter_group': group,
  'ep': group + 1,
  'page': page,
  'max_page': page + 9,
  'readEpisode': ['$group-1', '$group-${group + 1}'],
});

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'TV restores a filtered WebDAV backup with per-source history and folder metadata',
    () async {
      enableTvApp();
      final root = await Directory.systemTemp.createTemp('venera-tv-webdav-');
      addTearDown(() => root.delete(recursive: true));
      final data = await Directory('${root.path}/data').create();
      App.dataPath = data.path;
      App.cachePath = (await Directory('${root.path}/cache').create()).path;
      final comics = await Directory('${root.path}/comics').create();
      await File('${data.path}/local_path').writeAsString(comics.path);
      App.isBackgroundTask = true;
      await appdata.init();
      await AppTranslation.init();
      SingleInstanceCookieJar('${data.path}/cookie.db');
      addTearDown(() {
        SingleInstanceCookieJar.instance?.dispose();
        SingleInstanceCookieJar.instance = null;
      });
      await JsEngine().init();
      addTearDown(JsEngine().dispose);
      await ComicSourceManager().init();
      final history = HistoryManager();
      final favorites = LocalFavoritesManager();
      await history.init();
      addTearDown(history.close);
      await favorites.init();
      addTearDown(favorites.close);
      await App.readLater.init();
      addTearDown(App.readLater.close);
      await LocalManager().init();
      addTearDown(LocalManager().close);
      await App.domain.init(data.path);
      addTearDown(App.domain.close);
      await TranslationStore().init();
      addTearDown(TranslationStore().close);
      if (!deferredInitCompleter.isCompleted) deferredInitCompleter.complete();

      final dav = WebdavFixture();
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));
      server.listen(dav.serve);
      final config = ['http://127.0.0.1:${server.port}', 'fixture', 'fixture'];
      final sync = DataSync();
      appdata.settings['webdav'] = config;
      appdata.settings['webdavUseProxy'] = false;
      appdata.settings['syncLocalComics'] = false;
      appdata.settings['syncLocalComicImages'] = false;
      appdata.settings['disableSyncFields'] = 'color,@searchHistory';
      appdata.settings['color'] = 'blue';
      appdata.settings['deviceId'] = 'sender';
      appdata.settings['comicTileScale'] = 1.25;
      appdata.settings['readerScrollSpeed'] = 2.5;
      appdata.searchHistory = ['sender-only'];
      final initial = await sync.downloadData();
      expect(initial.errorMessage, isNull);
      expect(appdata.implicitData['hasCompletedInitialSync'], isTrue);

      final first = await _installComic('fixture_a');
      final second = await _installComic('fixture_b');
      final progress = [_progress(first, 2, 7), _progress(second, 4, 11)];
      for (final item in progress) {
        await history.addHistoryAsync(item);
      }
      final folders = {
        'Shared': [first, second],
        'Archived': [second],
      };
      for (final entry in folders.entries) {
        favorites.createFolder(entry.key);
        for (final item in entry.value) {
          expect(favorites.addComic(entry.key, item), isTrue);
        }
      }

      final uploaded = await sync.uploadData(force: true);
      expect(uploaded.errorMessage, isNull);
      final path = dav.writes.single;
      final version = appdata.settings['dataVersion'];
      expect(version, greaterThan(0));
      final archive = ZipDecoder().decodeBytes(dav.files[path]!);
      for (final name in [
        'history.db',
        'local_favorite.db',
        'comic_source/fixture_a.js',
        'comic_source/fixture_b.js',
      ]) {
        expect(archive.findFile(name)?.content, isNotEmpty, reason: name);
      }
      final snapshot =
          jsonDecode(utf8.decode(archive.findFile('appdata.json')!.content))
              as Map;
      final settings = snapshot['settings'] as Map;
      for (final key in ['color', 'deviceId', 'webdav', 'disableSyncFields']) {
        expect(settings.containsKey(key), isFalse, reason: key);
      }
      expect(snapshot.containsKey('searchHistory'), isFalse);
      expect(settings['comicTileScale'], 1.25);
      expect(settings['readerScrollSpeed'], 2.5);

      // Remove sender records before pulling into the simulated receiver.
      for (final item in progress) {
        history.remove(item.id, item.type);
      }
      for (final folder in folders.keys) {
        favorites.deleteFolder(folder);
      }
      expect(history.getAll(), isEmpty);
      expect(folders.keys.where(favorites.existsFolder), isEmpty);
      appdata.settings['deviceId'] = 'receiver';
      appdata.settings['color'] = 'green';
      appdata.searchHistory = ['receiver-only'];
      appdata.settings['readerScrollSpeed'] = 0.5;
      appdata.settings['comicTileScale'] = 0.75;
      appdata.settings['disableSyncFields'] = 'comicTileScale';
      appdata.settings['dataVersion'] = 0;
      await appdata.saveData(false);

      final restored = await tvSync();
      expect(restored.errorMessage, isNull);
      expect(restored.data, PullSyncOutcome.downloaded);
      expect(appdata.settings['dataVersion'], version);
      expect(dav.reads, [path]);
      expect(dav.writes, [path]);
      expect(history.getAll(), hasLength(2));
      for (final expected in progress) {
        final item = history.find(_id, expected.type)!;
        expect(
          item.sourceKey,
          expected.type == first.type ? 'fixture_a' : 'fixture_b',
        );
        expect(
          (item.group, item.ep, item.page, item.maxPage),
          (expected.group, expected.ep, expected.page, expected.maxPage),
        );
        expect(item.readEpisode, expected.readEpisode);
        expect(item.time, expected.time);
      }
      for (final entry in folders.entries) {
        expect(
          favorites.getFolderComics(entry.key).map((c) => c.type),
          unorderedEquals(entry.value.map((c) => c.type)),
        );
        for (final expected in entry.value) {
          final item = favorites.getComic(entry.key, _id, expected.type);
          expect(item.toJson(), expected.toJson());
          expect(item.time, expected.time);
        }
      }
      expect(appdata.settings['readerScrollSpeed'], 2.5);
      expect(appdata.settings['comicTileScale'], 0.75);
      expect(appdata.settings['color'], 'green');
      expect(appdata.settings['deviceId'], 'receiver');
      expect(appdata.settings['disableSyncFields'], 'comicTileScale');
      expect(appdata.settings['webdav'], config);
      expect(appdata.searchHistory, ['receiver-only']);

      // Check the asynchronous reads and visibility path used by the TV pages.
      final visibleHistory = await TvComicEntry.resolveAll(
        await history.getAllAsync(),
      );
      final visibleFavorites = await TvComicEntry.resolveAll(
        await favorites.getComicsInAsync(favorites.folderNames),
      );
      final identities = [
        for (final comic in [first, second]) (comic.type, _id),
      ];
      expect(
        visibleHistory.map((entry) => entry.identity),
        unorderedEquals(identities),
      );
      expect(
        visibleFavorites.map((entry) => entry.identity),
        unorderedEquals(identities),
      );
      final diagnostics = TvSyncDiagnostics.instance;
      if (tvSyncDiagnosticsEnabled) {
        num? value(String event, String field) =>
            diagnostics.events.lastWhere((e) => e.name == event).values[field];
        expect(value('before.history.read', 'count'), 0);
        expect(value('before.favorites.read', 'count'), 0);
        expect(value('after.history.read', 'count'), 2);
        expect(value('after.favorites.read', 'count'), 2);
        expect(value('after.favorites.store', 'memberships'), 3);
        expect(value('after.history.visible', 'count'), 2);
        expect(value('after.favorites.visible', 'count'), 2);
        expect(value('after.zip.entries', 'count'), 1);
        expect(value('after.zip.verified', 'bytes'), 5);
        expect(diagnostics.report, contains('task.download.Applying.running'));
        expect(diagnostics.report, contains('sync.downloaded'));
        for (final privateValue in [
          config.first,
          root.path,
          _id,
          first.name,
          'fixture',
        ]) {
          expect(diagnostics.report, isNot(contains(privateValue)));
        }
      } else {
        expect(diagnostics.events, isEmpty);
      }

      final empty = File('${root.path}/empty.venera');
      await empty.writeAsBytes(ZipEncoder().encode(Archive()));
      final emptyFailure = throwsA(
        isA<ImportException>().having(
          (error) => error.messageKey,
          'messageKey',
          'Backup file is corrupted or unsupported',
        ),
      );
      await expectLater(importAppData(empty), emptyFailure);
      expect(history.getAll(), hasLength(2));
      expect(favorites.getFolderComics('Shared'), hasLength(2));
      expect(appdata.settings['dataVersion'], version);
      expect(appdata.settings['webdav'], config);
      expect(dav.writes, [path]);

      await empty.writeAsBytes(
        ZipEncoder().encode(Archive()..add(ArchiveFile.directory('empty/'))),
      );
      await expectLater(importAppData(empty), emptyFailure);
      expect(history.getAll(), hasLength(2));
      expect(favorites.getFolderComics('Shared'), hasLength(2));

      // A previously skipped extraction can leave empty stores at this version.
      for (final item in progress) {
        history.remove(item.id, item.type);
      }
      for (final folder in folders.keys) {
        favorites.deleteFolder(folder);
      }
      expect(appdata.settings['dataVersion'], version);
      appdata.implicitData['webdavPendingPublish'] = {
        'fileName': path.split('/').last,
        'size': dav.files[path]!.length,
      };
      var guardedBeforeInspection = false;
      void inspectGuard() {
        if (diagnostics.events.lastOrNull?.name == 'restore.before.sync') {
          guardedBeforeInspection = sync.isApplyingBackup;
        }
      }

      diagnostics.addListener(inspectGuard);
      addTearDown(() => diagnostics.removeListener(inspectGuard));
      final recovered = await diagnostics.restoreLatest();
      expect(recovered.errorMessage, isNull);
      expect(dav.reads, [path, path]);
      expect(dav.writes, [path]);
      expect(history.getAll(), hasLength(2));
      expect(favorites.getFolderComics('Shared'), hasLength(2));
      expect(appdata.settings['dataVersion'], version);
      expect(appdata.settings['webdav'], config);
      expect(appdata.settings['deviceId'], 'receiver');
      if (tvSyncDiagnosticsEnabled) {
        expect(guardedBeforeInspection, isTrue);
        expect(diagnostics.report, contains('restore.finished'));
        expect(diagnostics.report, contains('restore.after.zip.verified'));
      }

      dav.files[path] = ZipEncoder().encode(Archive());
      final rejected = await diagnostics.restoreLatest();
      expect(
        rejected.errorMessage,
        'Backup file is corrupted or unsupported'.tl,
      );
      expect(history.getAll(), hasLength(2));
      expect(favorites.getFolderComics('Shared'), hasLength(2));
      expect(appdata.settings['dataVersion'], version);
      expect(appdata.settings['webdav'], config);
      expect(dav.writes, [path]);
    },
  );
}
