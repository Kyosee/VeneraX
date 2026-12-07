import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Limits request context without changing the saved glossary.
abstract final class GlossarySelection {
  static const maxEntries = 80;
  static final _spaces = RegExp(r'\s+');
  static final _cjkGap = RegExp(
    r'([\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー])\s+'
    r'(?=[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}ー])',
    unicode: true,
  );
  static final _word = RegExp(
    r'[\p{Script=Latin}\p{Script=Greek}\p{Script=Cyrillic}\p{Script=Arabic}\p{Script=Hebrew}\p{N}\p{M}_]',
    unicode: true,
  );

  static String _normalize(String value) => unorm
      .nfkc(value)
      .toLowerCase()
      .replaceAllMapped(_cjkGap, (match) => match[1]!)
      .replaceAll(_spaces, ' ')
      .trim();

  static Map<String, String> select(
    Map<String, String> glossary,
    List<String> texts,
  ) {
    if (glossary.isEmpty || texts.isEmpty) return const {};
    // Keep OCR blocks separate so two bubbles cannot invent a matching name.
    final blocks = texts
        .map(_normalize)
        .where((text) => text.isNotEmpty)
        .toList();
    if (blocks.isEmpty) return const {};
    final matches =
        <
          ({
            String source,
            String translation,
            int length,
            int count,
            int order,
          })
        >[];
    var order = 0;
    for (final entry in glossary.entries) {
      final term = _normalize(entry.key);
      final index = order++;
      if (term.isEmpty) continue;
      final leftWord = _word.hasMatch(term[0]);
      final rightWord = _word.hasMatch(term[term.length - 1]);
      var count = 0;
      for (final text in blocks) {
        var start = text.indexOf(term);
        while (start >= 0) {
          final end = start + term.length;
          if ((!leftWord || start == 0 || !_word.hasMatch(text[start - 1])) &&
              (!rightWord ||
                  end == text.length ||
                  !_word.hasMatch(text[end]))) {
            count++;
          }
          start = text.indexOf(term, end);
        }
      }
      if (count > 0) {
        matches.add((
          source: entry.key,
          translation: entry.value,
          length: term.runes.length,
          count: count,
          order: index,
        ));
      }
    }
    matches.sort((a, b) {
      var result = b.length.compareTo(a.length);
      if (result == 0) result = b.count.compareTo(a.count);
      return result == 0 ? a.order.compareTo(b.order) : result;
    });
    return {
      for (final match in matches.take(maxEntries))
        match.source: match.translation,
    };
  }
}
