import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:venera/foundation/image_provider/comic_image_codec.dart';
import 'package:venera/foundation/image_translation/llm_translator.dart';
import 'package:venera/foundation/image_translation/page_renderer.dart';
import 'package:venera/foundation/image_translation/translation_models.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/foundation/image_translation/translation_worker.dart';
import 'package:venera/foundation/log.dart';
import 'package:venera/utils/opencc.dart';
import 'package:venera/utils/translations.dart';

/// Result of the analysis stage: render-ready regions plus the language
/// distribution of ALL translatable blocks (including ones skipped for
/// already being in the target language) — the service uses the votes to
/// lock a comic's dominant language.
class PageAnalysis {
  PageAnalysis(this.regions, this.languageVotes, [this.newGlossary = const {}]);

  final List<TranslatedRegion> regions;
  final Map<String, int> languageVotes;

  /// Name/proper-noun translations the model reported for this page, to be
  /// merged into the comic's running glossary for later pages.
  final Map<String, String> newGlossary;
}

/// Result of the OCR-only stage ([PageTranslationPipeline.ocrPage]): everything
/// known about a page before the LLM is called. Split out so a batch caller can
/// OCR several pages, send their [pending] blocks in ONE translation request,
/// then fold the results back per page. [ready] holds regions that need no LLM
/// (local script conversions and incomplete blocks kept as original text).
class PageOcr {
  PageOcr(this.ready, this.pending, this.languageVotes);

  /// Regions finalized without a request, including empty preservation markers.
  final List<TranslatedRegion> ready;

  /// Blocks awaiting LLM translation, in order. Empty means the page needs no
  /// request; combined with an empty [ready] it means nothing translatable.
  final List<OcrBlock> pending;

  final Map<String, int> languageVotes;

  bool get isEmpty => ready.isEmpty && pending.isEmpty;
}

/// Per-page translation orchestrator. Runs on the main isolate but does no
/// heavy work itself: image decoding goes through the engine, detection/OCR
/// run inside the worker isolate, and translation is one request to the
/// user-configured LLM endpoint.
class PageTranslationPipeline {
  PageTranslationPipeline();

  /// OCR + translation. Returns render-ready regions; an empty list means
  /// the page has no text worth translating.
  Future<PageAnalysis> analyzePage(
    Uint8List imageBytes, {
    required String sourceLang,
    required String targetLang,
    Map<String, String> glossary = const {},
    bool dialogueOnly = false,
    List<TranslatedRegion> previous = const [],
  }) async {
    var ocr = await ocrPage(
      imageBytes,
      sourceLang: sourceLang,
      targetLang: targetLang,
      dialogueOnly: dialogueOnly,
      previous: previous,
    );
    if (ocr.pending.isEmpty) {
      return PageAnalysis(ocr.ready, ocr.languageVotes, const {});
    }
    var result = await LlmTranslator.translateBatch(
      ocr.pending.map((b) => b.text).toList(),
      targetLang,
      glossary: glossary,
      sourceLang: sourceLang,
    );
    var regions = [
      ...ocr.ready,
      ...regionsFromTranslation(ocr.pending, result.texts),
    ];
    return PageAnalysis(regions, ocr.languageVotes, result.glossary);
  }

  /// Whether the OCR isolate already holds its models — see
  /// [TranslationWorker.isWarm]. Lets a caller tell "loading the model" apart
  /// from "recognizing", which look identical from the outside but differ by
  /// seconds on the first page.
  bool get ocrIsWarm => TranslationWorker.instance.isWarm;

  /// OCR-only stage: decode, recognize, vote on language and apply the
  /// Local Chinese script conversion, returning blocks awaiting the model.
  /// Shared by [analyzePage] (reader, one page) and the batch pre-translation
  /// path (several pages, one request).
  Future<PageOcr> ocrPage(
    Uint8List imageBytes, {
    required String sourceLang,
    required String targetLang,
    bool dialogueOnly = false,
    List<TranslatedRegion> previous = const [],
  }) async {
    var image = await _decode(imageBytes);
    var paths = TranslationModels.workerPaths(sourceLang);
    var blocks = await TranslationWorker.instance.ocrPage(
      image,
      sourceLang: sourceLang,
      paths: paths,
      dialogueOnly: dialogueOnly,
    );
    return prepareOcrBlocks(blocks, targetLang: targetLang, previous: previous);
  }

  PageOcr prepareOcrBlocks(
    List<OcrBlock> blocks, {
    required String targetLang,
    List<TranslatedRegion> previous = const [],
  }) {
    blocks = blocks.where((b) => _isTranslatable(b.text)).toList();
    // The worker labels all Han text 'zh'; tell Traditional apart so it is
    // not mistaken for an already-Simplified page, and so a Traditional
    // comic locks as such.
    var langs = [
      for (var b in blocks)
        b.language == 'zh' && OpenCC.isMostlyTraditional(b.text)
            ? 'zh-TW'
            : b.language,
    ];
    var votes = <String, int>{};
    for (var lang in langs) {
      votes[lang] = (votes[lang] ?? 0) + 1;
    }
    var ready = <TranslatedRegion>[];
    var pending = <OcrBlock>[];
    for (var i = 0; i < blocks.length; i++) {
      var block = blocks[i];
      if (!block.isComplete) {
        // Retain failed line positions in the cache without erasing the block.
        ready.add(_region(block, ''));
        continue;
      }
      switch (sameLanguageAction(langs[i], targetLang)) {
        case SameLanguageAction.translate:
          final cached = matchingTranslation(block, previous);
          if (cached == null) {
            pending.add(block);
          } else {
            ready.add(_region(block, cached.text));
          }
        case SameLanguageAction.toTraditional:
        case SameLanguageAction.toSimplified:
          final convert = targetLang == 'zh'
              ? OpenCC.traditionalToSimplified
              : OpenCC.simplifiedToTraditional;
          List<String>? lineTexts;
          if (block.lines.isNotEmpty) {
            final source = block.lines.map((line) => line.text).join();
            final convertedRunes = convert(source).runes.toList();
            // Preserve phrase context across a physical line break.
            if (convertedRunes.length == source.runes.length) {
              var start = 0;
              lineTexts = [];
              for (final line in block.lines) {
                final end = start + line.text.runes.length;
                lineTexts.add(String.fromCharCodes(convertedRunes, start, end));
                start = end;
              }
            }
          }
          final converted = lineTexts?.join(' ') ?? convert(block.text);
          if (converted != block.text) {
            ready.add(_region(block, converted, lineTexts: lineTexts));
          }
        case SameLanguageAction.skip:
          break;
      }
    }
    return PageOcr(ready, pending, votes);
  }

  /// Reuses the text only for the same OCR lines at the same page position.
  /// Older rows have no source string, but still carry the exact line boxes.
  static TranslatedRegion? matchingTranslation(
    OcrBlock block,
    List<TranslatedRegion> previous,
  ) {
    for (final region in previous) {
      if (region.text.trim().isEmpty) continue;
      if (region.sourceText != null && region.sourceText != block.text) {
        continue;
      }
      if (region.eraseRects.length != block.eraseRects.length) continue;
      var matches = true;
      for (var i = 0; i < block.eraseRects.length; i++) {
        final a = block.eraseRects[i], b = region.eraseRects[i];
        if (a.left != b.left ||
            a.top != b.top ||
            a.right != b.right ||
            a.bottom != b.bottom) {
          matches = false;
          break;
        }
      }
      if (matches) return region;
    }
    return null;
  }

  /// Turns [pending] blocks and their aligned [texts] into render-ready
  /// regions. A missing reply must never be cached as a page with no text.
  List<TranslatedRegion> regionsFromTranslation(
    List<OcrBlock> pending,
    List<String> texts,
  ) {
    if (texts.length != pending.length ||
        texts.any((text) => text.trim().isEmpty)) {
      throw FormatException('Translation service returned incomplete text'.tl);
    }
    var regions = <TranslatedRegion>[];
    for (var i = 0; i < pending.length; i++) {
      var text = texts[i].trim();
      if (text == pending[i].text || !pending[i].isComplete) continue;
      regions.add(_region(pending[i], text));
    }
    return regions;
  }

  /// Renders [regions] over the page. Split from [analyzePage] so a page
  /// whose rendered image was evicted can be rebuilt from cached text alone.
  Future<Uint8List> renderPage(
    Uint8List imageBytes,
    List<TranslatedRegion> regions, {
    InpaintMode mode = InpaintMode.smart,
    void Function(List<TranslatedRegion>)? onSkipped,
  }) async {
    var image = await _decode(imageBytes);
    return renderTranslatedPage(
      imageBytes,
      image,
      regions,
      mode: mode,
      onSkipped: onSkipped,
    );
  }

  TranslatedRegion _region(
    OcrBlock block,
    String text, {
    List<String>? lineTexts,
  }) {
    return TranslatedRegion(
      rect: block.rect,
      eraseRect: block.eraseRect,
      eraseRects: block.eraseRects,
      text: text,
      sourceText: block.text,
      sourceLines: block.lines,
      lineTexts: lineTexts,
      reflow: lineTexts == null,
      backgroundColor: block.backgroundColor,
      textColor: block.textColor,
      lineHeight: block.lineHeight,
    );
  }

  bool _isTranslatable(String text) {
    if (text.length < 2) return false;
    // Pure digits/punctuation (page numbers, sfx dashes) are not worth a
    // translation pass.
    return text.runes.any((r) {
      return r > 0x2E80 || (r >= 0x41 && r <= 0x7A) || isScriptLetter(r);
    });
  }

  Future<RgbaImage> _decode(Uint8List bytes) async {
    // Bound decoded size: huge pages (webtoon strips) are downscaled so the
    // pipeline's RGBA buffers stay within a sane memory budget, and no
    // dimension exceeds common GPU texture limits (the rendered result goes
    // through Picture.toImage).
    const maxPixels = 12 * 1024 * 1024;
    const maxDimension = 8000;
    final codec = await decodeComicImage(
      bytes,
      getTargetSize: (w, h) {
        final scale = math.min(
          1.0,
          math.min(
            math.sqrt(maxPixels / (w * h)),
            maxDimension / math.max(w, h),
          ),
        );
        return ui.TargetImageSize(
          width: math.max(1, (w * scale).round()),
          height: math.max(1, (h * scale).round()),
        );
      },
    );
    ui.Image? image;
    try {
      image = (await codec.getNextFrame()).image;
      var data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) {
        throw Exception('Failed to read image pixels');
      }
      return RgbaImage(image.width, image.height, data.buffer.asUint8List());
    } finally {
      image?.dispose();
      codec.dispose();
    }
  }

  Future<void> release() async {
    TranslationWorker.instance.release();
  }
}

enum SameLanguageAction { translate, toTraditional, toSimplified, skip }

/// What to do with a block already labeled [blockLang] when translating into
/// [targetLang]. Chinese script conversions use local dictionaries.
SameLanguageAction sameLanguageAction(String blockLang, String targetLang) {
  if (blockLang == targetLang) return SameLanguageAction.skip;
  if (targetLang == 'zh-TW' && blockLang == 'zh') {
    return SameLanguageAction.toTraditional;
  }
  if (targetLang == 'zh' && blockLang == 'zh-TW') {
    return SameLanguageAction.toSimplified;
  }
  return SameLanguageAction.translate;
}

/// Kept for logging clarity when a page fails half-way; the worker reports
/// errors as exceptions already, so this is only used by the service layer.
void logTranslationFailure(Object error, StackTrace stack) {
  Log.error('Image Translation', error.toString(), stack);
}
