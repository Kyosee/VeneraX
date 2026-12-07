import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/cache_manager.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/image_translation/translation_config.dart';
import 'package:venera/foundation/image_translation/translation_pipeline.dart';
import 'package:venera/foundation/image_translation/translation_service.dart';
import 'package:venera/foundation/image_translation/translation_store.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/foundation/sqlite_connection.dart';
import 'package:venera/network/app_dio.dart';
import 'package:venera/utils/translations.dart';

Map<String, String> _terms() => {
  for (var i = 0; i < 2000; i++) 'Name${i.toString().padLeft(4, '0')}': '译名$i',
};

class _Adapter implements HttpClientAdapter {
  final payloads = <Map<String, dynamic>>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final messages = (options.data as Map)['messages'] as List;
    final payload =
        jsonDecode(messages.last['content'] as String) as Map<String, dynamic>;
    payloads.add(payload);
    return ResponseBody.fromString(
      jsonEncode({
        'choices': [
          {
            'message': {
              'content': jsonEncode({
                'lines': [
                  for (final line in payload['lines'] as List)
                    {'id': line['id'], 'text': '译文'},
                ],
              }),
            },
          },
        ],
      }),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }

  @override
  void close({bool force = false}) {}
}

class _PageFixture extends PageTranslationPipeline {
  @override
  bool get ocrIsWarm => true;

  @override
  Future<PageOcr> ocrPage(
    Uint8List bytes, {
    required String sourceLang,
    required String targetLang,
    bool dialogueOnly = false,
    List<TranslatedRegion> previous = const [],
  }) async => PageOcr([], [
    OcrBlock(
      rect: IntRect(0, 0, 1, 1),
      text: bytes.first == 1 ? 'Hello Name0007!' : 'Hello Name1999!',
      language: 'en',
      backgroundColor: 0,
      textColor: 0,
    ),
  ], {});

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
  setUpAll(AppTranslation.init);

  void useScript(String script) {
    appdata.settings['imageTranslationProviders'] = [
      {'id': 'fixture', 'kind': 'script', 'name': 'fixture'},
    ];
    appdata.settings['imageTranslationScripts'] = {'fixture': script};
  }

  setUp(() {
    appdata.settings['imageTranslationActiveProviderId'] = '';
    appdata.settings['imageTranslationScripts'] = {};
  });

  test(
    'HTTP payload contains only matches and omits an empty glossary',
    () async {
      appdata.settings['imageTranslationProviders'] = [
        {
          'id': 'fixture',
          'name': 'fixture',
          'url': 'https://example.invalid/v1',
          'model': 'fixture',
        },
      ];
      final terms = _terms();
      final adapter = _Adapter();
      final client = Dio()..httpClientAdapter = adapter;
      addTearDown(client.close);
      final wanted = {
        for (final key in terms.keys.skip(1992)) key: terms[key]!,
      };
      final result = await LlmTranslator.translateBatch(
        [wanted.keys.join(' ')],
        'zh',
        glossary: terms,
        client: client,
      );
      expect(result.texts, ['译文']);
      expect(adapter.payloads.single['glossary'], wanted);
      await LlmTranslator.translateBatch(
        ['No matching names'],
        'zh',
        glossary: terms,
        client: client,
      );
      expect(adapter.payloads.last.containsKey('glossary'), isFalse);
      await LlmTranslator.translateBatch(
        [terms.keys.take(100).join(' ')],
        'zh',
        glossary: terms,
        client: client,
      );
      expect((adapter.payloads.last['glossary'] as Map).length, 80);
      expect(terms, _terms());
    },
  );

  test('custom scripts receive the same filtered and capped context', () async {
    useScript('''
      function translate(input) {
        return input.texts.map(() => JSON.stringify(input.glossary));
      }
    ''');
    final terms = _terms();
    for (final (text, expected) in [
      ('Hello Name1999!', {'Name1999': '译名1999'}),
      ('Nothing matches', <String, String>{}),
      (
        terms.keys.take(100).join(' '),
        Map<String, String>.fromEntries(terms.entries.take(80)),
      ),
    ]) {
      final result = await LlmTranslator.translateBatch(
        [text],
        'zh',
        glossary: terms,
      );
      expect(jsonDecode(result.texts.single), expected);
    }
    expect(terms, _terms());
  });

  test(
    'single pages and grouped pre-translation keep the full saved table',
    () async {
      final temp = await Directory.systemTemp.createTemp('glossary-request-');
      final oldPath = App.dataPath, oldCache = App.cachePath;
      App.dataPath = temp.path;
      App.cachePath = '${temp.path}/images';
      await TranslationStore().init();
      await CacheManager().ready;
      addTearDown(() async {
        TranslationStore().close();
        DatabaseGateway.instance.closeManaged('${App.dataPath}/cache.db');
        CacheManager.instance = null;
        App.dataPath = oldPath;
        App.cachePath = oldCache;
        await temp.delete(recursive: true);
      });
      appdata.implicitData = {
        ComicGlossaries.termsKey: {'book@source': _terms()},
      };
      appdata.settings['imageTranslationSource'] = 'en';
      appdata.settings['imageTranslationTarget'] = 'zh';
      appdata.settings['comicSpecificSettings'] = <String, dynamic>{};
      appdata.settings['deviceSpecificSettings'] = <String, dynamic>{};
      useScript('''
      function translate(input) {
        return {
          texts: input.texts.map(() => JSON.stringify(input.glossary)),
          glossary: {LearnedName: '新名字'}
        };
      }
    ''');
      final service = ImageTranslationService.withPipeline(_PageFixture());
      service.reloadSyncedPrefs();
      final config = TranslationConfig.of('book', 'source');
      final chapter = ImageTranslationService.chapterIdentity(
        cid: 'book',
        sourceKey: 'source',
        eid: 'chapter',
        config: config,
      );
      String key(int page) => ImageTranslationService.cacheKeyFor(
        'source',
        'book',
        'chapter',
        page,
        config: config,
      );
      expect(
        await service.translateOne(
          key(1),
          'book@source',
          Uint8List.fromList([1]),
          config,
          chapter: chapter,
        ),
        isTrue,
      );
      expect(jsonDecode(TranslationStore().get(key(1))!.single.text), {
        'Name0007': '译名7',
      });
      final pages = [
        for (var i = 2; i <= 3; i++)
          (
            cacheKey: key(i),
            legacyCacheKey: null as String?,
            imageBytes: Uint8List.fromList([i - 1]),
          ),
      ];
      expect(
        await service.translatePageGroup(
          pages,
          'book@source',
          config,
          chapter: chapter,
        ),
        [true, true],
      );
      for (final page in pages) {
        expect(jsonDecode(TranslationStore().get(page.cacheKey)!.single.text), {
          'Name0007': '译名7',
          'Name1999': '译名1999',
        });
      }
      final expected = {..._terms(), 'LearnedName': '新名字'};
      expect(service.glossaryOf('book', 'source'), expected);
      final saved =
          jsonDecode(
                await File('${temp.path}/implicitData.json').readAsString(),
              )
              as Map;
      expect(ComicGlossaries.fromData(saved).termsFor('book@source'), expected);
    },
  );
}
