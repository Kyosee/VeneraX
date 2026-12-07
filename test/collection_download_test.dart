import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_collection_chapter_id.dart';
import 'package:venera/foundation/comic_collection_store.dart';
import 'package:venera/foundation/comic_source/collection_source.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/res.dart';
import 'package:venera/network/download.dart';
import 'package:venera/utils/translations.dart';

final class _HeldTaskWrite extends IOOverrides {
  _HeldTaskWrite({this.fail = false});
  bool fail;
  final started = Completer<void>();
  final release = Completer<void>();
  final snapshots = <String>[];

  @override
  File createFile(String path) {
    final file = super.createFile(path);
    return path.endsWith('downloading_tasks.json.tmp')
        ? _TaskFile(file, this)
        : file;
  }
}

class _TaskFile implements File {
  _TaskFile(this.file, this.writes);
  final File file;
  final _HeldTaskWrite writes;

  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    writes.snapshots.add(contents);
    if (!writes.started.isCompleted) {
      writes.started.complete();
      await writes.release.future;
    }
    if (writes.fail) throw const FileSystemException('Simulated write failure');
    return file.writeAsString(
      contents,
      mode: mode,
      encoding: encoding,
      flush: flush,
    );
  }

  @override
  File renameSync(String newPath) => file.renameSync(newPath);

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _SavedTask extends Fake implements DownloadTask {
  @override
  Map<String, dynamic> toJson() => {'id': 'latest-task'};
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sourceKey = 'collection_download_test';
  const collectionId = 'download_test';
  late Directory directory;
  late String originalDataPath;

  setUpAll(() async {
    directory = await Directory.systemTemp.createTemp(
      'venera-collection-test-',
    );
    originalDataPath = App.dataPath;
    App.dataPath = directory.path;
    await appdata.init();
    await AppTranslation.init();
  });

  tearDownAll(() async {
    await LocalManager().saveCurrentDownloadingTasks();
    await appdata.saveData(false);
    App.dataPath = originalDataPath;
    await directory.delete(recursive: true);
  });

  tearDown(() {
    ComicSourceManager().remove(sourceKey);
    ComicSourceManager().remove('comic_collection_$collectionId');
  });

  for (final fail in [false, true]) {
    test(
      'overlapping saves settle together and retain the latest snapshot (failed write: $fail)',
      () async {
        final manager = LocalManager();
        await manager.saveCurrentDownloadingTasks();
        final writes = _HeldTaskWrite(fail: fail);
        await IOOverrides.runWithIOOverrides(() async {
          final first = manager.saveCurrentDownloadingTasks();
          try {
            await writes.started.future;
            manager.downloadingTasks.add(_SavedTask());
            var returned = false;
            final second = manager.saveCurrentDownloadingTasks().then((_) {
              returned = true;
            });
            await Future<void>.delayed(Duration.zero);
            final returnedBeforeWrite = returned;
            writes.release.complete();
            await Future.wait([first, second]);
            expect(returnedBeforeWrite, isFalse);
            if (fail) {
              expect(
                jsonDecode(
                  await File(
                    '${directory.path}/downloading_tasks.json',
                  ).readAsString(),
                ),
                isEmpty,
              );
              writes.fail = false;
              await manager.saveCurrentDownloadingTasks();
            }
            expect(writes.snapshots.map(jsonDecode).toList(), [
              [],
              [
                {'id': 'latest-task'},
              ],
            ]);
            expect(
              jsonDecode(
                await File(
                  '${directory.path}/downloading_tasks.json',
                ).readAsString(),
              ),
              [
                {'id': 'latest-task'},
              ],
            );
          } finally {
            if (!writes.release.isCompleted) writes.release.complete();
            await first;
            writes.fail = false;
            manager.downloadingTasks.clear();
            await manager.saveCurrentDownloadingTasks();
          }
        }, writes);
      },
    );
  }

  Future<void> expectRecoveredMember({
    Map<String, String>? memberChapters = const {'missing-chapter': 'Chapter'},
    bool grouped = false,
    bool selected = false,
    bool retry = false,
  }) async {
    var memberAvailable = false;
    final infoRequests = <String>[];
    final pageRequests = <(String, String?)>[];
    final requested = Completer<void>();
    late ImagesDownloadTask task;
    final source = ComicSource(
      'Collection download test',
      sourceKey,
      null,
      null,
      null,
      null,
      const [],
      null,
      null,
      (id) async {
        infoRequests.add(id);
        if (id == 'unselected' || (id == 'missing' && !memberAvailable)) {
          return const Res.error('Member details unavailable');
        }
        return Res(
          ComicDetails.fromJson({
            'title': id,
            'cover': 'https://example.com/cover.png',
            'comicId': id,
            'sourceKey': sourceKey,
            'tags': <String, List<String>>{},
            'chapters': id == 'missing'
                ? memberChapters
                : <String, String>{'$id-chapter': 'Chapter'},
          }),
        );
      },
      null,
      (id, ep) async {
        pageRequests.add((id, ep));
        task.pause();
        if (!requested.isCompleted) requested.complete();
        return const Res(['pending-page']);
      },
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
    ComicSourceManager().add(source);
    appdata.settings[ComicCollectionStore.settingsKey] = [
      {
        'id': collectionId,
        'displayMode': grouped ? 'tabs' : 'flat',
        'members': [
          for (final id in ['ready', 'missing', if (selected) 'unselected'])
            {'sourceKey': sourceKey, 'comicId': id},
        ],
      },
    ];
    final collection = ComicCollectionStore.find(collectionId)!;
    final collectionSource = buildComicCollectionSource(collection);
    ComicSourceManager().add(collectionSource);
    final partial = (await loadCollectionInfo(collectionId)).data;
    final readyChapter = partial.chapters!.ids.first;
    final missingChapter = partial.chapters!.ids.firstWhere(
      (key) => decodeCollectionChapterId(key)!.comicId == 'missing',
    );
    expect(decodeCollectionChapterId(missingChapter)!.chapterId, isEmpty);
    infoRequests.clear();

    // Restore a task that already finished the first member before failing.
    File('${directory.path}/cover.png').writeAsBytesSync([
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      ...List.filled(120, 0),
    ]);
    final saved =
        ImagesDownloadTask(
          source: collectionSource,
          comicId: collectionId,
          comic: partial,
          chapters: selected ? [readyChapter, missingChapter] : null,
        ).toJson()..addAll({
          'path': directory.path,
          'cover': 'file://${directory.path}/cover.png',
          'images': {
            readyChapter: ['downloaded-image'],
          },
          'chapter': 1,
          'downloadedCount': 1,
          'totalCount': 1,
          'totalChapters': 2,
        });
    task = ImagesDownloadTask.fromJson(saved)!;
    addTearDown(task.pause);
    final failed = Completer<void>();
    task.addListener(() {
      if (task.isError && !failed.isCompleted) failed.complete();
    });
    memberAvailable = !retry;
    task.resume();
    if (retry) {
      await failed.future.timeout(const Duration(seconds: 6));
      expect(pageRequests, isEmpty);
      expect(task.message, contains('Member details unavailable'));
      expect(task.toJson()['chapter'], 1);
      expect(task.comic!.chapters!.ids, partial.chapters!.ids);
      memberAvailable = true;
      task.resume();
    }
    await requested.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(Duration.zero);

    expect(pageRequests, [
      for (final chapter in memberChapters?.keys ?? <String?>[null])
        ('missing', chapter),
    ]);
    expect(infoRequests, everyElement('missing'));
    expect(task.toJson()['chapter'], 1);
    expect(task.toJson()['downloadedCount'], 1);
    expect(task.toJson()['images'], {
      readyChapter: ['downloaded-image'],
    });
    final resolvedKeys = [
      for (final chapter in memberChapters?.keys ?? [''])
        encodeCollectionChapterId(
          sourceKey: sourceKey,
          comicId: 'missing',
          chapterId: chapter,
        ),
    ];
    expect(task.toJson()['totalChapters'], 1 + resolvedKeys.length);
    expect(task.chapters, selected ? [readyChapter, ...resolvedKeys] : null);
    if (grouped) {
      expect(task.comic!.chapters!.groups, [
        'ready',
        'missing',
        if (selected) 'unselected',
      ]);
      expect(task.comic!.chapters!.getGroup('missing').keys, resolvedKeys);
    }
    final restored = ImagesDownloadTask.fromJson(task.toJson())!;
    expect(restored.chapters, task.chapters);
    expect(restored.comic!.chapters!.toJson(), task.comic!.chapters!.toJson());
  }

  test('resumed collection resolves a failed member before loading pages', () {
    return expectRecoveredMember();
  });

  test('recovered member expands into every original chapter', () {
    return expectRecoveredMember(
      memberChapters: {'part/1': 'First', 'part:2': 'Second'},
    );
  });

  test(
    'selected grouped chapters expand without loading unselected members',
    () {
      return expectRecoveredMember(
        memberChapters: {'part/1': 'First', 'part:2': 'Second'},
        grouped: true,
        selected: true,
      );
    },
  );

  test('genuine single-chapter members retain a null chapter argument', () {
    return expectRecoveredMember(memberChapters: null);
  });

  test('unavailable metadata preserves progress and can recover on retry', () {
    return expectRecoveredMember(retry: true);
  });
}
