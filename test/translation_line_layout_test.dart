import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/page_renderer.dart';
import 'package:venera/foundation/image_translation/translation_pipeline.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/utils/opencc.dart';

OcrBlock _block(List<String> texts, {bool vertical = true}) {
  final lines = [
    for (var i = 0; i < texts.length; i++)
      OcrLine(
        rect: vertical
            ? IntRect(110 - i * 30, 20, 130 - i * 30, 160)
            : IntRect(20, 20 + i * 40, 180, 50 + i * 40),
        text: texts[i],
        vertical: vertical,
      ),
  ];
  return OcrBlock(
    rect: IntRect(10, 10, 190, 180),
    eraseRects: lines.map((line) => line.rect).toList(),
    text: texts.join(' '),
    lines: lines,
    language: 'zh',
    backgroundColor: 0xffffffff,
    textColor: 0xff000000,
    lineHeight: 20,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(OpenCC.init);
  final pipeline = PageTranslationPipeline();
  const layout = ui.Rect.fromLTRB(10, 10, 190, 180);

  test('local conversion keeps repeated lines and embedded spaces aligned', () {
    final block = _block(['這是 CD', '這是 CD', '14個小時']);
    final page = pipeline.prepareOcrBlocks([block], targetLang: 'zh');
    expect(page.pending, isEmpty);
    final saved = TranslatedRegion.fromJson(page.ready.single.toJson());
    expect(saved.lineTexts, ['这是 CD', '这是 CD', '14个小时']);
    expect(saved.sourceLines.map((line) => line.text), [
      '這是 CD',
      '這是 CD',
      '14個小時',
    ]);
    final columns = sourceTranslationColumns(saved, layout);
    expect(columns.map((line) => line.glyphs.join()), [
      '这是CD',
      '这是CD',
      '14个小时',
    ]);
    expect(columns.map((line) => line.rect.center.dx), [120, 90, 60]);
    expect(translationFits(saved, layout), isTrue);
  });

  test(
    'an unrecognized middle line survives caching without shifting its neighbours',
    () {
      final block = _block(['第一個', '', '第三個']);
      final page = pipeline.prepareOcrBlocks([block], targetLang: 'en');
      expect(page.pending, isEmpty);
      final saved = TranslatedRegion.fromJson(page.ready.single.toJson());
      expect(saved.text, isEmpty);
      expect(saved.sourceLines.map((line) => line.text), ['第一個', '', '第三個']);
      expect(saved.sourceLines.map((line) => line.recognized), [
        true,
        false,
        true,
      ]);
      expect(saved.sourceLines[2].rect.left, 50);
      expect(translationFits(saved, layout), isFalse);
      expect(
        PageTranslationPipeline.matchingTranslation(block, [saved]),
        isNull,
      );
    },
  );

  test(
    'cross-language replies reflow without inventing per-line alignment',
    () {
      final block = _block(['一個句子', '分兩行']);
      final regions = pipeline.regionsFromTranslation(
        [block],
        ['一个句子经过翻译以后更长了。'],
      );
      final saved = TranslatedRegion.fromJson(regions.single.toJson());
      expect(saved.lineTexts, isNull);
      expect(saved.reflow, isTrue);
      expect(saved.sourceLines, hasLength(2));
      expect(sourceTranslationColumns(saved, layout), isEmpty);
      expect(translationFits(saved, layout), isTrue);
    },
  );

  test('horizontal conversion retains the actual lines and phrase context', () {
    final page = pipeline.prepareOcrBlocks([
      _block(['乾隆年間', '乾乾淨淨'], vertical: false),
    ], targetLang: 'zh');
    final saved = TranslatedRegion.fromJson(page.ready.single.toJson());
    expect(saved.lineTexts, ['乾隆年间', '干干净净']);
    expect(saved.sourceLines.every((line) => line.vertical == false), isTrue);
    expect(translationFits(saved, layout), isTrue);
  });

  test(
    'conversion keeps phrase context across lines and Unicode boundaries',
    () {
      final page = pipeline.prepareOcrBlocks([
        _block(['乾', '隆年間𠌥', '乾乾', '淨淨']),
      ], targetLang: 'zh');
      expect(page.ready.single.lineTexts, ['乾', '隆年间𠆿', '干干', '净净']);
    },
  );

  test('a square fragment inherits a supported vertical reading direction', () {
    final first = OcrLine(
      rect: IntRect(70, 20, 90, 120),
      text: '這是豎排',
      vertical: true,
    );
    final last = OcrLine(
      rect: IntRect(40, 20, 60, 40),
      text: '字',
      vertical: null,
    );
    final region = TranslatedRegion(
      rect: IntRect(30, 10, 100, 130),
      text: '这是竖排 字',
      sourceText: '這是豎排 字',
      sourceLines: [first, last],
      lineTexts: ['这是竖排', '字'],
      eraseRects: [first.rect, last.rect],
      backgroundColor: 0xffffffff,
      textColor: 0xff000000,
    );
    final restored = TranslatedRegion.fromJson(region.toJson());
    expect(restored.sourceLines.last.vertical, isNull);
    final columns = sourceTranslationColumns(
      restored,
      const ui.Rect.fromLTRB(30, 10, 100, 130),
    );
    expect(columns.map((column) => column.glyphs.join()), ['这是竖排', '字']);
  });

  test('old cache rows remain readable without guessed new metadata', () {
    final saved = TranslatedRegion.fromJson({
      'l': 10,
      't': 10,
      'r': 190,
      'b': 180,
      'text': '旧缓存',
      'bg': 0xffffffff,
      'fg': 0xff000000,
    });
    expect(saved.sourceLines, isEmpty);
    expect(saved.lineTexts, isNull);
    expect(saved.reflow, isFalse);
    expect(translationFits(saved, layout), isTrue);
  });

  for (final mode in InpaintMode.values) {
    for (final overlap in ['direct', 'guard', 'layout', 'chain']) {
      test(
        '$overlap overlap preserves failed source pixels in ${mode.name}',
        () async {
          final original = Uint8List(120 * 90 * 4)
            ..fillRange(0, 120 * 90 * 4, 255);
          for (var y = 25; y < 36; y++) {
            for (var x = 65; x < 69; x++) {
              final offset = (y * 120 + x) * 4;
              original.fillRange(offset, offset + 3, 0);
            }
          }
          TranslatedRegion region(
            IntRect rect,
            String text, {
            IntRect? erase,
          }) => TranslatedRegion(
            rect: rect,
            eraseRect: erase,
            text: text,
            backgroundColor: 0xffffffff,
            textColor: 0xff000000,
          );
          final valid = region(
            IntRect(
              10,
              10,
              overlap == 'guard' || overlap == 'chain' ? 58 : 75,
              75,
            ),
            '译文',
            erase: overlap == 'layout' ? IntRect(10, 10, 50, 75) : null,
          );
          final failed = region(IntRect(60, 10, 100, 75), '');
          final regions = overlap == 'chain'
              ? [region(IntRect(1, 10, 8, 75), '字'), valid, failed]
              : [valid, failed];
          final layouts = translationLayoutRects(regions);
          for (var i = 0; i < regions.length - 1; i++) {
            expect(translationFits(regions[i], layouts[i]), isTrue);
          }
          final skipped = <TranslatedRegion>[];
          final png = await renderTranslatedPage(
            Uint8List(0),
            RgbaImage(120, 90, Uint8List.fromList(original)),
            regions,
            mode: mode,
            onSkipped: skipped.addAll,
          );
          final codec = await ui.instantiateImageCodec(png);
          final image = (await codec.getNextFrame()).image;
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          expect(data!.buffer.asUint8List(), original);
          expect(skipped, regions);
          image.dispose();
          codec.dispose();
        },
      );
    }
    for (final vertical in [true, false]) {
      test(
        'unfittable ${vertical ? 'vertical' : 'horizontal'} text preserves pixels in ${mode.name}',
        () async {
          final original = Uint8List(80 * 80 * 4)
            ..fillRange(0, 80 * 80 * 4, 255);
          for (var y = 22; y < 35; y++) {
            for (var x = 22; x < 25; x++) {
              final offset = (y * 80 + x) * 4;
              original.fillRange(offset, offset + 3, 0);
            }
          }
          final region = TranslatedRegion(
            rect: IntRect(20, 20, 30, 40),
            text: vertical ? '甲' * 200 : 'long reply ' * 100,
            reflow: true,
            backgroundColor: 0xffffffff,
            textColor: 0xff000000,
          );
          final skipped = <TranslatedRegion>[];
          final rendered = await renderTranslatedPage(
            Uint8List(0),
            RgbaImage(80, 80, Uint8List.fromList(original)),
            [region],
            mode: mode,
            onSkipped: skipped.addAll,
          );
          expect(skipped, [region]);
          final codec = await ui.instantiateImageCodec(rendered);
          final image = (await codec.getNextFrame()).image;
          final data = await image.toByteData(
            format: ui.ImageByteFormat.rawRgba,
          );
          expect(data!.buffer.asUint8List(), original);
          image.dispose();
          codec.dispose();
        },
      );
    }
  }
}
