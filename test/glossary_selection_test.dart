import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/glossary_selection.dart';

void main() {
  test(
    'a 2,000-term table sends only current-text matches and stays intact',
    () {
      final terms = {for (var i = 0; i < 2000; i++) 'Name$i': '译名$i'};
      final selected = GlossarySelection.select(terms, [
        'Name7 talks to Name1999.',
        'Name7 meets Name123.',
      ]);
      expect(selected, {
        'Name7': '译名7',
        'Name1999': '译名1999',
        'Name123': '译名123',
      });
      expect(terms.length, 2000);
      expect(GlossarySelection.select(terms, ['No matching name']), isEmpty);
      expect(GlossarySelection.select(terms, []), isEmpty);
    },
  );

  test(
    'matches normalized spelling without changing outgoing term spelling',
    () {
      final terms = {
        'Ａｌｉｃｅ': '爱丽丝',
        'Café': '咖啡',
        'まひろ': '真寻',
        '홍길동': '洪吉童',
        'ソフィー': '索菲',
      };
      expect(
        GlossarySelection.select(terms, [
          'ALICE visits Cafe\u0301.',
          'ま ひ\nろさん',
          '홍 길동은',
          'ソ フ ィ ーさん',
        ]),
        terms,
      );
    },
  );

  test('characters outside Hangul syllables do not match unrelated Jamo', () {
    const terms = {'\uD7A4': 'boundary', '\u1113\u1161': 'jamo'};
    expect(GlossarySelection.select(terms, ['\uD7A4']), {'\uD7A4': 'boundary'});
    expect(GlossarySelection.select(terms, ['\u1113\u1161']), {
      '\u1113\u1161': 'jamo',
    });
  });

  test(
    'word boundaries reject embedded names but allow punctuation and CJK suffixes',
    () {
      const terms = {'Ann': '安', 'Anna': '安娜', 'Alice': '爱丽丝', 'まひろ': '真寻'};
      expect(
        GlossarySelection.select(terms, ['Anna annual Alicex Alice2 myAlice']),
        {'Anna': '安娜'},
      );
      expect(GlossarySelection.select(terms, ["Ann! Alice's Aliceさん、まひろさん"]), {
        'Ann': '安',
        'Alice': '爱丽丝',
        'まひろ': '真寻',
      });
    },
  );

  test('separate OCR blocks never create a source term across bubbles', () {
    expect(GlossarySelection.select({'まひろ': '真寻'}, ['まひ', 'ろ']), isEmpty);
  });

  test('caps requests at 80 prioritizing longer then frequent matches', () {
    final terms = {
      for (var i = 0; i < 100; i++)
        'Name${i.toString().padLeft(3, '0')}': '译名$i',
      'LongCharacter': '长名字',
    };
    final texts = [terms.keys.join(' '), 'Name099 Name099'];
    final selected = GlossarySelection.select(terms, texts);
    expect(selected.length, 80);
    expect(selected.keys.first, 'LongCharacter');
    expect(selected.keys.elementAt(1), 'Name099');
    expect(selected.keys.contains('Name098'), isFalse);
    expect(GlossarySelection.select(terms, texts).keys, selected.keys);
    expect(terms.length, 101);
  });
}
