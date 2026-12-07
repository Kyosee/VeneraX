import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';
import 'package:venera/foundation/image_translation/glossary_file.dart';

void main() {
  const terms = {'まひろ': '真寻', 'みはり': '美波里'};

  GlossaryFileData decode(String text, String extension) =>
      GlossaryFile.decode(utf8.encode(text), extension);

  Matcher formatError(String message) => throwsA(
    isA<FormatException>().having((error) => error.message, 'message', message),
  );

  group('GlossaryFile', () {
    test(
      'full-capacity long CJK exports fit and round-trip in every format',
      () {
        final full = {
          for (var i = 0; i < ComicGlossaries.maxEntries; i++)
            '${String.fromCharCode(0x4e00 + i)}${'名' * 15}': '译' * 16,
        };
        for (final extension in GlossaryFile.extensions) {
          final encoded = utf8.encode(
            GlossaryFile.encode(
              full,
              extension,
              sourceLang: 'ja',
              targetLang: 'zh',
            ),
          );
          expect(encoded.length, lessThanOrEqualTo(GlossaryFile.maxBytes));
          expect(GlossaryFile.decode(encoded, extension).terms, full);
        }
      },
    );
    for (final extension in GlossaryFile.extensions) {
      test('$extension round-trips glossary entries', () {
        final encoded = GlossaryFile.encode(
          terms,
          extension,
          sourceLang: 'ja',
          targetLang: 'zh',
        );
        final result = decode(encoded, extension);
        expect(result.terms, terms);
        expect(result.invalidEntries, isEmpty);
        expect(result.sourceLang, extension == 'json' ? 'ja' : null);
        expect(result.targetLang, extension == 'json' ? 'zh' : null);
      });
    }

    test('JSON accepts a simple mapping and preserves language metadata', () {
      expect(decode('{"まひろ":"真寻"}', 'json').terms, {'まひろ': '真寻'});
      final result = decode(
        '{"version":1,"sourceLang":"ja","targetLang":"zh",'
            '"terms":{"まひろ":"真寻"}}',
        'json',
      );
      expect(result.sourceLang, 'ja');
      expect(result.targetLang, 'zh');
      expect(result.terms, {'まひろ': '真寻'});
    });

    test('JSON handles escaped quotes and Unicode escapes', () {
      expect(
        decode(r'{"\u7530\u4e2d":"Tanaka","\"Hana\"":"花"}', 'json').terms,
        {'田中': 'Tanaka', '"Hana"': '花'},
      );
    });

    test('export escapes quoted terms in every format', () {
      const quoted = {'"Hana"': '花', 'A=B': '等号'};
      for (final extension in GlossaryFile.extensions) {
        expect(
          decode(GlossaryFile.encode(quoted, extension), extension).terms,
          quoted,
        );
      }
    });

    test('UTF-8 BOM, uppercase extensions and CRLF are accepted', () {
      final result = decode(
        '\ufeff Source , TRANSLATION \r\nまひろ,真寻\r\n\r\nみはり,美波里\r\n',
        '.CSV',
      );
      expect(result.terms, terms);
    });

    test('CSV handles quoted delimiters, doubled quotes and line breaks', () {
      final result = decode(
        'source,translation\r\n"name,other",名称\r\n'
            '"""Hana""",花\r\n"two\r\nlines",名称\r\n',
        'csv',
      );
      expect(result.terms, {'"Hana"': '花'});
      expect(result.invalidEntries.map((entry) => entry.key), [
        'name,other',
        'two\r\nlines',
      ]);
    });

    test('TSV handles quoted tab fields without losing column boundaries', () {
      final result = decode(
        'source\ttranslation\n"two\twords"\t名称\n田中\tTanaka\n',
        'tsv',
      );
      expect(result.terms, {'田中': 'Tanaka'});
      expect(result.invalidEntries.single.key, 'two\twords');
    });

    test('TXT accepts tabs and the first equals sign, with blank lines', () {
      final result = decode(
        '\n  まひろ = 真寻 \r\nみはり\t美波里\r\nName=Alias=Other\n',
        'txt',
      );
      expect(result.terms, {...terms, 'Name': 'Alias=Other'});
    });

    test('TXT export uses tabs so equals signs in terms round-trip', () {
      const withEquals = {'Name=Alias': '名称'};
      final text = GlossaryFile.encode(withEquals, 'txt');
      expect(text, 'Name=Alias\t名称\n');
      expect(decode(text, 'txt').terms, withEquals);
    });

    test(
      'semantic invalid entries are reported without losing valid entries',
      () {
        final result = decode(
          jsonEncode({
            '田中': 'Tanaka',
            '': 'missing',
            '123': '数字',
            'url': 'https://example.com',
            'Long': 'a' * 17,
            'new\nline': '换行',
            'tab\tname': '制表',
            'control\u0000': '控制',
            'delete\u007f': '控制',
            '  花  ': ' Hana ',
          }),
          'json',
        );
        expect(result.terms, {'田中': 'Tanaka', '花': 'Hana'});
        expect(result.invalidEntries, hasLength(8));
      },
    );

    test('more than 80 valid terms are preserved for the import preview', () {
      final many = {for (var i = 0; i < 100; i++) 'Name$i': '译名$i'};
      expect(decode(jsonEncode(many), 'json').terms, many);
    });

    test('a malformed duplicate cannot hide the valid spelling', () {
      final result = decode(r'{"Name\n":"名称","Name":"名称"}', 'json');
      expect(result.terms, {'Name': '名称'});
      expect(result.invalidEntries, hasLength(1));
    });

    test('identical duplicate entries are deduplicated', () {
      for (final entry in [
        ('txt', '田中=Tanaka\n 田中 = Tanaka \n'),
        ('csv', 'source,translation\n田中,Tanaka\n田中,Tanaka\n'),
        ('tsv', 'source\ttranslation\n田中\tTanaka\n田中\tTanaka\n'),
        ('json', '{"田中":"Tanaka","田中":"Tanaka"}'),
      ]) {
        expect(decode(entry.$2, entry.$1).terms, {'田中': 'Tanaka'});
      }
    });

    test(
      'conflicting duplicates are rejected, including escaped JSON keys',
      () {
        for (final entry in [
          ('txt', '田中=Tanaka\n田中=Another\n'),
          ('csv', 'source,translation\n田中,Tanaka\n田中,Another\n'),
          ('tsv', 'source\ttranslation\n田中\tTanaka\n田中\tAnother\n'),
          ('json', '{"田中":"Tanaka","田中":"Another"}'),
          ('json', r'{"田中":"Tanaka","\u7530\u4e2d":"Another"}'),
          ('json', '{"version":1,"terms":{"田中":"Tanaka","田中":"Another"}}'),
        ]) {
          expect(
            () => decode(entry.$2, entry.$1),
            formatError('Glossary file has conflicting duplicate terms'),
            reason: entry.$1,
          );
        }
      },
    );

    test('JSON rejects malformed input and unsupported schemas', () {
      for (final text in [
        '{',
        '[]',
        'null',
        '{"Name":123}',
        '{"Name":null}',
        '{"Name":123,"Name":"名称"}',
        '{"version":1,"terms":{"Name":null,"Name":"名称"}}',
        '{"terms":{"Name":"名称"}}',
        '{"version":2,"terms":{}}',
        '{"version":1.5,"terms":{}}',
        '{"version":1,"terms":[]}',
        '{"version":1,"terms":{},"sourceLang":23}',
        '{"version":1,"terms":{},"targetLang":null}',
        '{"version":1,"terms":{},"other":true}',
        '{"version":1,"terms":{},"terms":{"Name":"名称"}}',
      ]) {
        expect(
          () => decode(text, 'json'),
          formatError('Invalid glossary file format'),
          reason: text,
        );
      }
    });

    test('CSV and TSV require the two-column header and valid quoting', () {
      for (final text in [
        'Name,名称',
        'source,translation,extra\nName,名称,other',
        'source,translation\nName,名称,other',
        'source,translation\nName',
        'source,translation\n"Name,名称',
        'source,translation\nN"ame,名称',
        'source,translation\n"Name"extra,名称',
        'source,translation\n"Name" ,名称',
      ]) {
        expect(
          () => decode(text, 'csv'),
          formatError('Invalid glossary file format'),
          reason: text,
        );
      }
      expect(
        () => decode('source,translation\nName,名称', 'tsv'),
        formatError('Invalid glossary file format'),
      );
    });

    test(
      'TXT rejects rows without a separator or with too many tab columns',
      () {
        for (final text in ['Name', 'Name\t名称\tExtra']) {
          expect(
            () => decode(text, 'txt'),
            formatError('Invalid glossary file format'),
          );
        }
      },
    );

    test('invalid UTF-8 is rejected', () {
      expect(
        () => GlossaryFile.decode([0xc3, 0x28], 'txt'),
        formatError('Glossary file must use UTF-8'),
      );
    });

    test('the byte limit includes BOM and multi-byte UTF-8', () {
      final exact = utf8.encode('{}${' ' * (GlossaryFile.maxBytes - 2)}');
      expect(GlossaryFile.decode(exact, 'json').terms, isEmpty);
      expect(
        () => GlossaryFile.decode([...exact, 32], 'json'),
        formatError('Glossary file is too large'),
      );
      expect(
        () => GlossaryFile.decode([0xef, 0xbb, 0xbf, ...exact], 'json'),
        formatError('Glossary file is too large'),
      );
    });

    test('unsupported extensions are rejected for import and export', () {
      expect(
        () => decode('{}', 'xlsx'),
        formatError('Unsupported glossary file format'),
      );
      expect(
        () => GlossaryFile.encode(terms, 'xlsx'),
        formatError('Unsupported glossary file format'),
      );
    });

    test('empty maps round-trip in every format', () {
      for (final extension in GlossaryFile.extensions) {
        expect(
          decode(GlossaryFile.encode({}, extension), extension).terms,
          isEmpty,
        );
      }
    });

    test('decoded data is immutable', () {
      final result = decode('{"Name":"名称"}', 'json');
      expect(() => result.terms['Other'] = '其他', throwsUnsupportedError);
      expect(
        () => result.invalidEntries.add(const MapEntry('', '')),
        throwsUnsupportedError,
      );
    });
  });
}
