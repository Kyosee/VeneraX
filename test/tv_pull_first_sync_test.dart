import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/tv_platform.dart';
import 'package:venera/init.dart' show deferredInitCompleter;
import 'package:venera/network/cookie_jar.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

import 'fixtures/webdav_fixture.dart';

Map<String, dynamic> _appdataOf(List<int> backup) {
  final archive = ZipDecoder().decodeBytes(backup);
  return jsonDecode(utf8.decode(archive.findFile('appdata.json')!.content))
      as Map<String, dynamic>;
}

/// [backup] as a phone publishes it: phones also send the reading setup that a
/// TV keeps to itself.
List<int> _asPhoneBackup(List<int> backup, Map<String, dynamic> reading) {
  final archive = ZipDecoder().decodeBytes(backup);
  final json = _appdataOf(backup);
  (json['settings'] as Map).addAll(reading);
  // Same name, so it replaces the TV's copy.
  archive.addFile(ArchiveFile.string('appdata.json', jsonEncode(json)));
  return ZipEncoder().encode(archive);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a TV given a new server pulls its backup before it ever uploads',
    () async {
      enableTvApp();
      final root = await Directory.systemTemp.createTemp('venera-tv-pull-');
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
      appdata.settings['webdavUseProxy'] = false;
      appdata.settings['syncLocalComics'] = false;
      appdata.settings['syncLocalComicImages'] = false;

      // A version left from another account must not outrank this server.
      appdata.settings['dataVersion'] = 99;
      appdata.implicitData['hasCompletedInitialSync'] = true;
      await sync.switchToNewServer(config);
      expect(appdata.settings['webdav'], config);
      expect(appdata.settings['dataVersion'], 0);
      expect(appdata.implicitData['hasCompletedInitialSync'], isFalse);
      expect(
        (await sync.uploadData(force: true)).errorMessage,
        'Initial sync not completed',
      );

      final empty = await sync.pullFirstSync();
      expect(empty.dataOrNull, PullSyncOutcome.serverEmpty);
      expect(appdata.implicitData['hasCompletedInitialSync'], isTrue);
      expect(dav.writes, isEmpty);

      // The phone's library, published once and renamed as the phone's.
      favorites.createFolder('Phone shelf');
      appdata.settings['comicTileScale'] = 1.25;
      // The TV's reading setup, kept out of every backup.
      appdata.settings['readerMode'] = 'galleryRightToLeft';
      appdata.settings['tvLayoutMode'] = 'fitWidth';
      expect((await sync.uploadData(force: true)).errorMessage, isNull);
      final tvName = dav.writes.single;
      expect(tvName, contains('.androidtv.'));
      final published = _appdataOf(dav.files[tvName]!)['settings'] as Map;
      expect(published['comicTileScale'], 1.25);
      for (final key in ['readerMode', 'tvLayoutMode']) {
        expect(published.containsKey(key), isFalse, reason: key);
      }
      final phoneName = tvName.replaceFirst(
        RegExp(r'-\d+\.androidtv\.'),
        '-7.android.',
      );
      dav.files[phoneName] = _asPhoneBackup(dav.files.remove(tvName)!, {
        'readerMode': 'continuousTopToBottom',
        'tvLayoutMode': 'doublePage',
      });

      // The TV's own copy differs everywhere and claims a higher version.
      favorites.deleteFolder('Phone shelf');
      appdata.settings['comicTileScale'] = 0.75;
      appdata.settings['dataVersion'] = 99;
      await appdata.saveData(false);
      await sync.switchToNewServer(config);
      final pulled = await sync.pullFirstSync();
      expect(pulled.errorMessage, isNull);
      expect(pulled.dataOrNull, PullSyncOutcome.downloaded);
      expect(dav.reads, [phoneName]);
      expect(dav.writes, [tvName]);
      expect(appdata.settings['dataVersion'], 7);
      expect(favorites.existsFolder('Phone shelf'), isTrue);
      expect(appdata.settings['comicTileScale'], 1.25);
      expect(appdata.settings['readerMode'], 'galleryRightToLeft');
      expect(appdata.settings['tvLayoutMode'], 'fitWidth');

      // Pressing sync again with nothing changed publishes nothing.
      final again = await sync.pullFirstSync();
      expect(again.dataOrNull, PullSyncOutcome.upToDate);
      expect(dav.reads, [phoneName]);
      expect(dav.writes, [tvName]);

      // A change made on the TV goes up under its own retention quota.
      favorites.createFolder('TV shelf');
      appdata.implicitData['webdavPendingChanges'] = true;
      final pushed = await sync.pullFirstSync();
      expect(pushed.dataOrNull, PullSyncOutcome.uploaded);
      expect(dav.writes, hasLength(2));
      expect(dav.writes.last, contains('-8.androidtv.'));
      expect(appdata.settings['dataVersion'], 8);
      expect(sync.hasPendingChanges, isFalse);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
