import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_pipeline.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/utils/data_sync.dart';

class _Sync extends ChangeNotifier implements DataSync {
  int changes = 0;
  @override
  void onTranslationsChanged() => changes++;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Writes {
  final started = Completer<void>();
  Completer<void>? gate;
  bool fail = false;
  final snapshots = <String>[];
}

class _File implements File {
  _File(this.path, this.writes);
  @override
  final String path;
  final _Writes writes;
  @override
  Future<File> writeAsString(
    String contents, {
    FileMode mode = FileMode.write,
    Encoding encoding = utf8,
    bool flush = false,
  }) async {
    writes.snapshots.add(contents);
    if (!writes.started.isCompleted) writes.started.complete();
    await writes.gate?.future;
    if (writes.fail) throw const FileSystemException('Simulated full disk');
    return this;
  }

  @override
  Future<File> rename(String path) async => this;
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Pipeline extends Fake implements PageTranslationPipeline {
  Map<String, String> sent = {};
  Map<String, int> votes = {};
  Map<String, String> learned = {};

  @override
  Future<PageAnalysis> analyzePage(
    Uint8List imageBytes, {
    required String sourceLang,
    required String targetLang,
    Map<String, String> glossary = const {},
    bool dialogueOnly = false,
    List<TranslatedRegion> previous = const [],
  }) async {
    sent = Map.of(glossary);
    return PageAnalysis(
      [
        TranslatedRegion(
          rect: IntRect(0, 0, 2, 2),
          text: 'paid translation',
          backgroundColor: 0,
          textColor: 0,
        ),
      ],
      votes,
      learned,
    );
  }

  @override
  Future<Uint8List> renderPage(
    Uint8List bytes,
    List<TranslatedRegion> regions, {
    InpaintMode mode = InpaintMode.smart,
    void Function(List<TranslatedRegion>)? onSkipped,
  }) async => Uint8List.fromList([42]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ImageTranslationService service;
  late _Pipeline pipeline;
  late Directory temp;
  late String oldPath, oldCache;
  late _Sync sync;
  setUp(() async {
    oldPath = App.dataPath;
    oldCache = App.cachePath;
    temp = Directory.systemTemp.createTempSync('glossary-service-');
    App.dataPath = temp.path;
    App.cachePath = '${temp.path}/cache';
    await TranslationStore().init();
    await CacheManager().ready;
    pipeline = _Pipeline();
    service = ImageTranslationService.withPipeline(pipeline);
    appdata.implicitData = {
      'healthy': {'value': 'keep'},
      ComicGlossaries.termsKey: {
        'a@src': {'まひろ': '真寻'},
        'b@src': {'まひろ': '真弘'},
      },
    };
    appdata.settings['imageTranslationSource'] = 'ja';
    appdata.settings['imageTranslationTarget'] = 'zh';
    appdata.settings['comicSpecificSettings'] = <String, dynamic>{};
    appdata.settings['deviceSpecificSettings'] = <String, dynamic>{};
    service.reloadSyncedPrefs();
    sync = _Sync();
    DataSync.instance = sync;
  });
  tearDown(() async {
    DataSync.instance = null;
    service.reloadSyncedPrefs();
    TranslationStore().close();
    DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
    CacheManager.instance = null;
    App.dataPath = oldPath;
    App.cachePath = oldCache;
    await temp.delete(recursive: true);
  });

  Future<String> translate(String cid, int page) async {
    final config = TranslationConfig.of(cid, 'src');
    final key = ImageTranslationService.cacheKeyFor(
      'src',
      cid,
      'chapter',
      page,
      config: config,
    );
    expect(
      await service.translateOne(
        key,
        '$cid@src',
        Uint8List.fromList([1]),
        config,
        chapter: ImageTranslationService.chapterIdentity(
          cid: cid,
          sourceKey: 'src',
          eid: 'chapter',
          config: config,
        ),
      ),
      isTrue,
    );
    return key;
  }

  void sourceFor(String cid, String language) {
    appdata.settings.setEnabledComicSpecificSettings(cid, 'src', true);
    appdata.settings.setReaderSetting(
      cid,
      'src',
      'imageTranslationSource',
      language,
    );
  }

  Future<void> share() => service.importGlossary(
    'b',
    'src',
    {},
    fromComic: 'a@src',
    shared: true,
    replace: false,
    preferImported: true,
  );

  test(
    'shared import and edits persist together and notify sync after saving',
    () async {
      await service.importGlossary(
        'b',
        'src',
        {},
        fromComic: 'a@src',
        shared: true,
        replace: false,
        preferImported: true,
      );
      await service.setGlossaryEntry('a', 'src', 'みはり', '美波里');
      final saved =
          jsonDecode(
                await File('${temp.path}/implicitData.json').readAsString(),
              )
              as Map;
      expect(ComicGlossaries.fromData(saved).membersOf('a@src'), {
        'a@src',
        'b@src',
      });
      expect(service.glossaryOf('b', 'src')['みはり'], '美波里');
      expect(saved['healthy'], {'value': 'keep'});
      expect(sync.changes, 2);
    },
  );

  test(
    'failed import preserves memory and the old file and does not sync',
    () async {
      await appdata.writeImplicitData();
      final before = await File(
        '${temp.path}/implicitData.json',
      ).readAsString();
      final writes = _Writes()..fail = true;
      await IOOverrides.runZoned(() async {
        await expectLater(
          service.importGlossary(
            'b',
            'src',
            {'みはり': '美波里'},
            replace: true,
            preferImported: true,
          ),
          throwsA(isA<FileSystemException>()),
        );
      }, createFile: (path) => _File(path, writes));
      expect(service.glossaryOf('b', 'src'), {'まひろ': '真弘'});
      expect(
        await File('${temp.path}/implicitData.json').readAsString(),
        before,
      );
      expect(sync.changes, 0);
    },
  );

  test(
    'restore and an overlapping edit serialize without losing either',
    () async {
      final writes = _Writes()..gate = Completer<void>();
      await IOOverrides.runZoned(() async {
        final restore = service.restoreSyncedPrefs({
          ComicGlossaries.termsKey: {
            'a@src': {'かえで': '枫'},
          },
        }, replace: true);
        await writes.started.future;
        final edit = service.setGlossaryEntry('a', 'src', 'みはり', '美波里');
        writes.gate!.complete();
        await Future.wait([restore, edit]);
      }, createFile: (path) => _File(path, writes));
      expect(service.glossaryOf('a', 'src'), {'かえで': '枫', 'みはり': '美波里'});
      expect(sync.changes, 1);
      expect(
        jsonDecode(writes.snapshots.last)[ComicGlossaries.termsKey]['a@src'],
        {'かえで': '枫', 'みはり': '美波里'},
      );
    },
  );

  test(
    'failed restore drops a cache first read while its save was pending',
    () async {
      sourceFor('b', 'auto');
      final writes = _Writes()
        ..gate = Completer<void>()
        ..fail = true;
      await IOOverrides.runZoned(() async {
        final restore = service.restoreSyncedPrefs({
          'imageTranslationComicLangs': {'b@src': 'ko'},
          ComicGlossaries.termsKey: {
            'a@src': {'かえで': '枫'},
          },
        }, replace: true);
        final failed = expectLater(
          restore,
          throwsA(isA<FileSystemException>()),
        );
        await writes.started.future;
        service.glossaryOf('a', 'src');
        expect(
          service.canShareGlossary('b', 'src', fromComic: 'a@src'),
          isFalse,
        );
        writes.gate!.complete();
        await failed;
      }, createFile: (path) => _File(path, writes));
      expect(service.glossaryOf('a', 'src'), {'まひろ': '真寻'});
      expect(service.canShareGlossary('b', 'src', fromComic: 'a@src'), isTrue);
      expect(sync.changes, 0);
    },
  );

  test(
    'queued stale preview is rejected without overwriting a new edit',
    () async {
      final expected = service.glossaryOf('b', 'src');
      final edit = service.setGlossaryEntry('b', 'src', 'かえで', '枫');
      final import = service.importGlossary(
        'b',
        'src',
        {'みはり': '美波里'},
        replace: true,
        preferImported: true,
        expectedCurrent: expected,
      );
      final rejected = expectLater(import, throwsFormatException);
      await edit;
      await rejected;
      expect(service.glossaryOf('b', 'src'), {'まひろ': '真弘', 'かえで': '枫'});
    },
  );

  test(
    'a language change pauses the linked table and wrong-language file update is rejected',
    () async {
      await service.importGlossary(
        'b',
        'src',
        {},
        fromComic: 'a@src',
        shared: true,
        replace: false,
        preferImported: true,
      );
      appdata.settings.setEnabledComicSpecificSettings('b', 'src', true);
      appdata.settings.setReaderSetting(
        'b',
        'src',
        'imageTranslationTarget',
        'en',
      );
      expect(service.isGlossaryLanguageCompatible('a', 'src'), isTrue);
      expect(service.isGlossaryLanguageCompatible('b', 'src'), isFalse);
      await expectLater(
        service.importGlossary(
          'a',
          'src',
          {'みはり': 'Mihari'},
          shared: true,
          replace: true,
          preferImported: true,
          sourceLang: 'ja',
          targetLang: 'en',
        ),
        throwsFormatException,
      );
      expect(service.glossaryOf('a', 'src'), {'まひろ': '真寻'});
      await service.detachGlossary('b', 'src');
      expect(service.isGlossaryLanguageCompatible('b', 'src'), isTrue);
    },
  );

  test('a rejected term does not write or signal a sync', () async {
    expect(await service.setGlossaryEntry('a', 'src', '', '空'), isFalse);
    expect(File('${temp.path}/implicitData.json').existsSync(), isFalse);
    expect(sync.changes, 0);
  });

  test('malformed backup field types preserve all glossary data', () async {
    await share();
    final before = jsonEncode(appdata.implicitData);
    for (final key in ComicGlossaries.keys) {
      await expectLater(
        service.restoreSyncedPrefs({key: 'invalid'}, replace: true),
        throwsFormatException,
      );
      expect(jsonEncode(appdata.implicitData), before);
      expect(service.glossaryMembers('a', 'src'), {'a@src', 'b@src'});
    }
  });

  test('clearing rejects a changed set of affected comics', () async {
    final members = service.glossaryMembers('a', 'src');
    await share();
    await expectLater(
      service.clearGlossary('a', 'src', expectedMembers: members),
      throwsFormatException,
    );
    expect(service.glossaryOf('b', 'src'), {'まひろ': '真寻'});
  });

  test(
    'malformed nested backup structures cannot replace healthy shared data',
    () async {
      await share();
      final before = jsonEncode(appdata.implicitData);
      final saved = await File('${temp.path}/implicitData.json').readAsString();
      for (final prefs in [
        {
          ComicGlossaries.termsKey: {'a@src': 'broken'},
        },
        {
          ComicGlossaries.termsKey: {
            'a@src': {'name': 42},
          },
        },
        {
          ComicGlossaries.blockedKey: {'a@src': 'broken'},
        },
        {
          ComicGlossaries.groupsKey: {
            'group': {
              'members': ['a@src', 'b@src'],
              'terms': 'broken',
              'blocked': <String>[],
            },
          },
        },
        {
          ComicGlossaries.groupsKey: {
            'group': {
              'members': ['a@src', 'bad@'],
              'terms': {'name': '译名'},
              'blocked': <String>[],
            },
          },
        },
      ]) {
        await expectLater(
          service.restoreSyncedPrefs(prefs, replace: true),
          throwsFormatException,
        );
        expect(jsonEncode(appdata.implicitData), before);
        expect(
          await File('${temp.path}/implicitData.json').readAsString(),
          saved,
        );
      }
    },
  );

  test('a new shared member invalidates an earlier import preview', () async {
    final expected = service.glossaryMembers('a', 'src');
    await service.importGlossary(
      'c',
      'src',
      {},
      fromComic: 'a@src',
      shared: true,
      replace: true,
      preferImported: true,
    );
    await expectLater(
      service.importGlossary(
        'b',
        'src',
        {},
        fromComic: 'a@src',
        shared: true,
        replace: true,
        preferImported: true,
        expectedMembers: expected,
      ),
      throwsFormatException,
    );
    expect(service.glossaryMembers('a', 'src'), {'a@src', 'c@src'});
    expect(service.glossaryOf('b', 'src'), {'まひろ': '真弘'});
  });

  test(
    'ja and auto sharing fixes ja and later ko cannot read or learn',
    () async {
      sourceFor('b', 'auto');
      await share();
      expect(service.glossaryLanguages('b', 'src').source, 'ja');
      sourceFor('a', 'ko');
      pipeline.learned = {'미하리': '美波里'};
      await translate('a', 1);
      expect(pipeline.sent, isEmpty);
      expect(service.glossaryOf('b', 'src'), {'まひろ': '真寻'});
      await expectLater(
        service.setGlossaryEntry('a', 'src', '미하리', '美波里'),
        throwsFormatException,
      );
      await expectLater(
        service.clearGlossary('a', 'src'),
        throwsFormatException,
      );
      expect(service.glossaryOf('b', 'src'), {'まひろ': '真寻'});
    },
  );

  test(
    'unknown auto waits for a lock and a different detected language is isolated',
    () async {
      sourceFor('a', 'auto');
      sourceFor('b', 'auto');
      await share();
      pipeline.votes = {'ja': 4};
      pipeline.learned = {'みはり': '美波里'};
      await translate('a', 1);
      expect(pipeline.sent, isEmpty);
      expect(service.glossaryLanguages('a', 'src').source, 'ja');
      expect(service.glossaryOf('b', 'src')['みはり'], '美波里');
      await translate('a', 2);
      expect(pipeline.sent['みはり'], '美波里');
      pipeline.votes = {'ko': 4};
      pipeline.learned = {'미하리': '美波里'};
      await translate('b', 1);
      expect(pipeline.sent, isEmpty);
      expect(service.isGlossaryLanguageCompatible('b', 'src'), isFalse);
      expect(service.glossaryOf('a', 'src').containsKey('미하리'), isFalse);
      await translate('b', 2);
      expect(pipeline.sent, isEmpty);
    },
  );

  test(
    'sharing rejects conflicting detected locks even with auto settings',
    () async {
      sourceFor('a', 'auto');
      sourceFor('b', 'auto');
      appdata.implicitData['imageTranslationComicLangs'] = {
        'a@src': 'ja',
        'b@src': 'ko',
      };
      service.reloadSyncedPrefs();
      expect(service.canShareGlossary('b', 'src', fromComic: 'a@src'), isFalse);
      await expectLater(share(), throwsFormatException);
      expect(service.glossaryMembers('a', 'src'), {'a@src'});
    },
  );

  test('a failed optional learned-term write keeps the paid page', () async {
    await Directory('${temp.path}/implicitData.json').create();
    pipeline.learned = {'みはり': '美波里'};
    final key = await translate('a', 1);
    expect(TranslationStore().get(key)!.single.text, 'paid translation');
    expect(
      await service.hasRenderedPage(key, TranslationConfig.of('a', 'src').mode),
      isTrue,
    );
    expect(service.glossaryOf('a', 'src'), {'まひろ': '真寻'});
  });

  test(
    'whole-comic retranslation and clearing pages retain shared terms',
    () async {
      await share();
      final key = await translate('a', 1);
      await service.retranslate('a', 'src');
      expect(TranslationStore().get(key), isNull);
      expect(service.glossaryOf('a', 'src'), {'まひろ': '真寻'});
      expect(service.glossaryMembers('a', 'src'), {'a@src', 'b@src'});
      await service.clearAllTranslationCache();
      expect(service.glossaryOf('b', 'src'), {'まひろ': '真寻'});
    },
  );
}
