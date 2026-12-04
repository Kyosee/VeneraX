import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/js_engine.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/network/download.dart';
import 'package:venera/network/images.dart';
import 'package:venera/utils/translations.dart';

import 'fixtures/download_png.dart';

const _sourceKey = 'download_integrity_test';
final _png = downloadPng();

final class _HeldWriteIO extends IOOverrides {
  final started = Completer<void>();
  final release = Completer<void>();

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    if (path.contains('.redownload-') &&
        path.endsWith('0.png') &&
        !started.isCompleted) {
      return _HeldWriteFile(file, started, release.future);
    }
    return file;
  }
}

class _HeldWriteFile implements File {
  _HeldWriteFile(this.file, this.started, this.release);
  final File file;
  final Completer<void> started;
  final Future<void> release;
  @override
  String get path => file.path;
  @override
  Future<File> writeAsBytes(
    List<int> bytes, {
    FileMode mode = FileMode.write,
    bool flush = false,
  }) async {
    started.complete();
    await release;
    return file.writeAsBytes(bytes, mode: mode, flush: flush);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 15));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Download did not settle');
    await Future<void>.delayed(const Duration(milliseconds: 20));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory root;
  late ComicSource source;
  var coverRequests = 0;

  setUpAll(() async {
    Log.isMuted = true;
    root = Directory.systemTemp.createTempSync('venera-download-integrity-');
    App.dataPath = root.path;
    App.cachePath = '${root.path}/cache';
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await appdata.init();
    await AppTranslation.init();
    await JsEngine().init();
    await ComicSourceManager().init();
    await LocalManager().init();
    appdata.settings[CacheManager.directorySetting] = '';
    CacheManager.instance = null;
    await CacheManager().ready;
    source = ComicSource(
      'Download integrity test',
      _sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      null,
      null,
      (id, ep) async =>
          Res(id.startsWith('empty-pages') ? <String>[] : ['page']),
      (image, cid, eid) =>
          Future<Map<String, dynamic>>.error('Page unavailable'),
      (url, cid) {
        coverRequests++;
        return Future<Map<String, dynamic>>.error('Cover unavailable');
      },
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
    ComicSourceManager().add(source);
    debugDefaultTargetPlatformOverride = null;
  });

  tearDownAll(() async {
    await LocalManager().saveCurrentDownloadingTasks();
    await appdata.saveData(false);
    ComicSourceManager().remove(_sourceKey);
    LocalManager().close();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    CacheManager.instance = null;
    await root.delete(recursive: true);
    Log.isMuted = false;
  });

  Future<ImagesDownloadTask> prepare(
    String id, {
    bool emptyCover = false,
    bool singleChapter = false,
  }) async {
    final cover = 'https://integrity.invalid/$id/cover.png';
    await CacheManager().writeCache(
      ImageDownloader.thumbnailCacheKey(cover, _sourceKey),
      emptyCover ? <int>[] : _png,
    );
    await CacheManager().writeCache(
      ImageDownloader.imageCacheKey(
        'page',
        _sourceKey,
        id,
        singleChapter ? '' : 'chapter1',
      ),
      _png,
    );
    final comic = ComicDetails.fromJson({
      'title': id,
      'cover': cover,
      'comicId': id,
      'sourceKey': _sourceKey,
      'tags': <String, List<String>>{},
      if (!singleChapter) 'chapters': {'chapter1': 'Chapter 1'},
    });
    final task = ImagesDownloadTask(source: source, comicId: id, comic: comic);
    addTearDown(task.pause);
    return task;
  }

  Future<void> settle(ImagesDownloadTask task) => _until(
    () => task.isError || LocalManager().find(task.id, task.comicType) != null,
  );

  test('healthy download produces readable cover and page', () async {
    final task = await prepare('healthy');
    task.resume();
    await settle(task);
    expect(task.isError, isFalse, reason: task.message);
    final local = LocalManager().find(task.id, task.comicType)!;
    final pages = await LocalManager().getImages(task.id, task.comicType, 1);
    expect(pages, hasLength(1));
    expect(await File(pages.single.substring(7)).readAsBytes(), _png);
    expect(await local.coverFile.readAsBytes(), _png);
  });

  for (final single in [true, false]) {
    test('empty source list is not completed (single: $single)', () async {
      final task = await prepare('empty-pages-$single', singleChapter: single);
      task.resume();
      await settle(task);
      expect(task.isError, isTrue);
      expect(LocalManager().find(task.id, task.comicType), isNull);
      expect(task.message, contains('No images'));
    });
  }

  test('empty cached cover is evicted and retried, never completed', () async {
    final task = await prepare('empty-cover', emptyCover: true);
    coverRequests = 0;
    task.resume();
    await settle(task);
    expect(task.isError, isTrue);
    expect(LocalManager().find(task.id, task.comicType), isNull);
    expect(coverRequests, greaterThan(0));
    expect(
      await CacheManager().findCache(
        ImageDownloader.thumbnailCacheKey(task.comic!.cover, _sourceKey),
      ),
      isNull,
    );
  });

  test(
    'resumed completion verifies files, then retry fills missing pages',
    () async {
      final original = await prepare('restored');
      final dir = Directory('${LocalManager().path}/restored')..createSync();
      File('${dir.path}/cover.png').writeAsBytesSync(_png);
      final task = ImagesDownloadTask.fromJson(
        original.toJson()..addAll({
          'path': dir.path,
          'cover': 'file://${dir.path}/cover.png',
          'images': {
            'chapter1': ['page'],
          },
          'chapter': 1,
          'totalCount': 1,
          'downloadedCount': 1,
        }),
      )!;
      addTearDown(task.pause);
      task.resume();
      await settle(task);
      expect(task.isError, isTrue);
      expect(LocalManager().find(task.id, task.comicType), isNull);
      task.resume();
      await _until(() => LocalManager().find(task.id, task.comicType) != null);
      expect(await File('${dir.path}/chapter1/0.png').readAsBytes(), _png);
    },
  );

  Future<ImagesDownloadTask> prepareRepair(
    String id, {
    bool single = false,
  }) async {
    final original = await prepare(id, singleChapter: single);
    original.resume();
    await settle(original);
    expect(original.isError, isFalse);
    final local = LocalManager().find(id, original.comicType)!;
    if (!single) {
      final other = Directory('${local.baseDir}/other')..createSync();
      File('${other.path}/0.png').writeAsBytesSync(_png);
    }
    final task = ImagesDownloadTask(
      source: source,
      comicId: id,
      comic: original.comic,
      chapters: single ? null : ['chapter1'],
      redownload: true,
    );
    addTearDown(task.pause);
    return task;
  }

  for (final single in [false, true]) {
    test(
      'repair switches only verified files, preserving other chapters (single: $single)',
      () async {
        final task = await prepareRepair('repair-$single', single: single);
        final old = LocalManager().find(task.id, task.comicType)!;
        final oldPages = await LocalManager().getImages(
          task.id,
          task.comicType,
          1,
        );
        task.resume();
        await _until(() => task.isComplete || task.isError);
        expect(task.isError, isFalse, reason: task.message);
        final fresh = LocalManager().find(task.id, task.comicType)!;
        expect(fresh.id, old.id);
        expect(fresh.createdAt, old.createdAt);
        expect(fresh.downloadedChapters, old.downloadedChapters);
        expect(await fresh.coverFile.readAsBytes(), _png);
        final pages = await LocalManager().getImages(
          task.id,
          task.comicType,
          1,
        );
        expect(pages, hasLength(1));
        expect(pages.single, isNot(oldPages.single));
        expect(await File(pages.single.substring(7)).readAsBytes(), _png);
        if (!single) {
          expect(
            await File('${fresh.baseDir}/other/0.png').readAsBytes(),
            _png,
          );
        }
        task.cancel();
        expect(await File(pages.single.substring(7)).readAsBytes(), _png);
      },
    );
  }

  test(
    'failed and cancelled repair retain the old chapter and cover',
    () async {
      final task = await prepareRepair('repair-failure');
      final old = LocalManager().find(task.id, task.comicType)!;
      final oldPages = await LocalManager().getImages(
        task.id,
        task.comicType,
        1,
      );
      await CacheManager().delete(
        ImageDownloader.imageCacheKey('page', _sourceKey, task.id, 'chapter1'),
      );
      task.resume();
      await _until(() => task.isError);
      expect(task.canKeepDownloadedPages, isFalse);
      expect(
        await LocalManager().getImages(task.id, task.comicType, 1),
        oldPages,
      );
      expect(await old.coverFile.readAsBytes(), _png);
      final stage = task.path!;
      task.cancel();
      await _until(() => !Directory(stage).existsSync());
      expect(await File(oldPages.single.substring(7)).readAsBytes(), _png);
      expect(await old.coverFile.readAsBytes(), _png);
    },
  );

  test(
    'repair resumes saved state without replacing old data before success',
    () async {
      final task = await prepareRepair('repair-resume');
      final old = LocalManager().find(task.id, task.comicType)!;
      await CacheManager().delete(
        ImageDownloader.imageCacheKey('page', _sourceKey, task.id, 'chapter1'),
      );
      task.resume();
      await _until(() => task.isError);
      final restored = ImagesDownloadTask.fromJson(task.toJson())!;
      expect(restored.redownload, isTrue);
      addTearDown(restored.pause);
      await CacheManager().writeCache(
        ImageDownloader.imageCacheKey('page', _sourceKey, task.id, 'chapter1'),
        _png,
      );
      restored.resume();
      await _until(() => restored.isComplete || restored.isError);
      expect(restored.isError, isFalse, reason: restored.message);
      final fresh = LocalManager().find(task.id, task.comicType)!;
      expect(fresh.directory, old.directory);
      expect(fresh.chapterDirectories['chapter1'], contains('.redownload-'));
      expect(
        await LocalManager().getImages(task.id, task.comicType, 1),
        hasLength(1),
      );
    },
  );

  test(
    'stale queue after database commit never rewrites the active chapter',
    () async {
      final task = await prepareRepair('repair-stale-queue');
      task.resume();
      await _until(() => task.isComplete || task.isError);
      expect(task.isError, isFalse, reason: task.message);
      final local = LocalManager().find(task.id, task.comicType)!;
      final page = File(
        (await LocalManager().getImages(
          task.id,
          task.comicType,
          1,
        )).single.substring(7),
      );
      final modified = DateTime.utc(2020);
      page.setLastModifiedSync(modified);
      final stale = ImagesDownloadTask.fromJson(
        task.toJson()..addAll({'chapter': 0, 'index': 0, 'downloadedCount': 0}),
      )!;
      stale.resume();
      await _until(() => stale.isComplete || stale.isError);
      expect(stale.isError, isFalse);
      expect(page.lastModifiedSync().toUtc(), modified);
      expect(await page.readAsBytes(), _png);
      expect(
        LocalManager().find(task.id, task.comicType)!.chapterDirectories,
        local.chapterDirectories,
      );
      stale.cancel();
      expect(page.existsSync(), isTrue);
    },
  );

  for (final cancel in [false, true]) {
    test(
      'active repair write settles safely before ${cancel ? 'cancel cleanup' : 'resume'}',
      () async {
        final task = await prepareRepair('repair-writing-$cancel');
        final oldPages = await LocalManager().getImages(
          task.id,
          task.comicType,
          1,
        );
        final io = _HeldWriteIO();
        addTearDown(() {
          if (!io.release.isCompleted) io.release.complete();
        });
        IOOverrides.runWithIOOverrides(task.resume, io);
        await io.started.future.timeout(const Duration(seconds: 10));
        final stage = Directory(task.path!);
        if (cancel) {
          task.cancel();
        } else {
          task.pause();
          task.resume();
        }
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(
          stage.existsSync(),
          isTrue,
          reason: 'Wait for the open write before cleaning or resuming',
        );
        expect(
          await LocalManager().getImages(task.id, task.comicType, 1),
          oldPages,
        );
        expect(await File(oldPages.single.substring(7)).readAsBytes(), _png);
        io.release.complete();
        if (cancel) {
          await _until(() => !stage.existsSync());
          expect(
            await LocalManager().getImages(task.id, task.comicType, 1),
            oldPages,
          );
        } else {
          await _until(() => task.isComplete || task.isError);
          expect(task.isError, isFalse, reason: task.message);
          final pages = await LocalManager().getImages(
            task.id,
            task.comicType,
            1,
          );
          expect(await File(pages.single.substring(7)).readAsBytes(), _png);
        }
      },
    );
  }

  test('failed database commit leaves old data readable and can retry', () async {
    final task = await prepareRepair('repair-db-failure');
    final oldPages = await LocalManager().getImages(task.id, task.comicType, 1);
    final db = sqlite3.open('${App.dataPath}/local.db');
    db.execute(
      "CREATE TRIGGER fail_repair BEFORE INSERT ON comics WHEN NEW.id = 'repair-db-failure' BEGIN SELECT RAISE(FAIL, 'test commit failure'); END;",
    );
    try {
      task.resume();
      await _until(() => task.isComplete || task.isError);
      expect(task.isError, isTrue);
      expect(
        await LocalManager().getImages(task.id, task.comicType, 1),
        oldPages,
      );
      expect(await File(oldPages.single.substring(7)).readAsBytes(), _png);
    } finally {
      db.execute('DROP TRIGGER fail_repair;');
      db.dispose();
    }
    task.resume();
    await _until(() => task.isComplete || task.isError);
    expect(task.isError, isFalse, reason: task.message);
  });

  for (final legacy in [false, true]) {
    test(
      'backup restore keeps this device repaired files (legacy: $legacy)',
      () async {
        final task = await prepareRepair('repair-backup-$legacy');
        final backup = '${root.path}/before-repair-$legacy.db';
        await writeDatabaseSnapshot('${App.dataPath}/local.db', backup);
        final db = sqlite3.open(backup);
        try {
          if (legacy) {
            db.execute('ALTER TABLE comics DROP COLUMN chapter_directories;');
          } else {
            db.execute(
              'UPDATE comics SET chapter_directories = ?, cover = ? WHERE id = ?;',
              [
                '{"chapter1":".redownload-other-device/chapter1"}',
                '.redownload-other-device/cover.png',
                task.id,
              ],
            );
          }
        } finally {
          db.dispose();
        }
        task.resume();
        await _until(() => task.isComplete || task.isError);
        expect(task.isError, isFalse, reason: task.message);
        final repaired = LocalManager().find(task.id, task.comicType)!;
        final pages = await LocalManager().getImages(
          task.id,
          task.comicType,
          1,
        );
        await LocalManager().restoreFrom(backup);
        final restored = LocalManager().find(task.id, task.comicType)!;
        expect(restored.chapterDirectories, repaired.chapterDirectories);
        expect(
          await LocalManager().getImages(task.id, task.comicType, 1),
          pages,
        );
        expect(await restored.coverFile.readAsBytes(), _png);
        expect(await File(pages.single.substring(7)).readAsBytes(), _png);
      },
    );
  }
}
