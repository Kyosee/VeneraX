import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/comic_glossary.dart';

void main() {
  test('malformed shared members keep the independent snapshots readable', () {
    for (final bad in ['', 'missing-separator', 'bad@', '@bad']) {
      final store = ComicGlossaries.fromData({
        ComicGlossaries.termsKey: {
          'a@src': {'まひろ': '真寻'},
        },
        ComicGlossaries.groupsKey: {
          'bad-group': {
            'members': ['a@src', bad],
            'terms': {'まひろ': 'Changed'},
            'blocked': <String>[],
          },
        },
      });
      expect(store.termsFor('a@src'), {'まひろ': '真寻'});
      expect(store.membersOf('a@src'), {'a@src'});
    }
  });
  test(
    'selected export keeps only selected members and single exports are copies',
    () {
      final store = ComicGlossaries.fromData({
        ComicGlossaries.termsKey: {
          'a@src': {'まひろ': '真寻'},
        },
      });
      for (final key in ['b@src', 'c@src']) {
        store.importTerms(
          key,
          {},
          shareWith: 'a@src',
          replace: true,
          preferImported: true,
          sourceLang: 'ja',
          targetLang: 'zh',
        );
      }
      final pair = ComicGlossaries.fromData(
        store.forComics({'a@src', 'b@src'}),
      );
      expect(pair.comicKeys, {'a@src', 'b@src'});
      expect(pair.membersOf('b@src'), {'a@src', 'b@src'});
      expect(pair.languagesFor('b@src'), (source: 'ja', target: 'zh'));
      final single = ComicGlossaries.fromData(store.forComics({'b@src'}));
      expect(single.toData()[ComicGlossaries.groupsKey], isEmpty);
      expect(single.termsFor('b@src'), {'まひろ': '真寻'});
    },
  );

  ComicGlossaries seed() => ComicGlossaries.fromData({
    ComicGlossaries.termsKey: {
      'a@source': {'まひろ': '真寻', 'みはり': '美波里'},
      'b@source': {'まひろ': '真弘', 'かえで': '枫'},
      'healthy@source': {'もみじ': '红叶'},
    },
  });

  test('independent merge copies names and resolves conflicts explicitly', () {
    final store = seed();
    store.importTerms(
      'b@source',
      store.termsFor('a@source'),
      replace: false,
      preferImported: false,
    );
    expect(store.termsFor('b@source'), {'まひろ': '真弘', 'みはり': '美波里', 'かえで': '枫'});
    store.setTerm('a@source', 'まひろ', '真昼');
    expect(store.termsFor('b@source')['まひろ'], '真弘');
    expect(store.termsFor('healthy@source'), {'もみじ': '红叶'});
  });

  test('replace removes previous terms but preserves unrelated comics', () {
    final store = seed();
    store.importTerms(
      'b@source',
      store.termsFor('a@source'),
      replace: true,
      preferImported: true,
    );
    expect(store.termsFor('b@source'), store.termsFor('a@source'));
    expect(store.termsFor('b@source').containsKey('かえで'), isFalse);
    expect(store.termsFor('healthy@source'), {'もみじ': '红叶'});
  });

  test('shared edits, learning, blocks and detach follow membership', () {
    var store = seed();
    store.importTerms(
      'b@source',
      {},
      shareWith: 'a@source',
      replace: false,
      preferImported: true,
    );
    expect(store.membersOf('a@source'), {'a@source', 'b@source'});
    store.setTerm('b@source', 'まひろ', '真昼');
    store.learn('a@source', {'まひろ': '旧名', 'もみじ': '红叶'});
    expect(store.termsFor('b@source')['まひろ'], '真昼');
    expect(store.termsFor('b@source')['もみじ'], '红叶');
    store.removeTerm('b@source', 'みはり', block: true);
    store.learn('a@source', {'みはり': '美波里'});
    expect(store.termsFor('a@source').containsKey('みはり'), isFalse);
    store = ComicGlossaries.fromData(jsonDecode(jsonEncode(store.toData())));
    expect(store.membersOf('a@source'), {'a@source', 'b@source'});
    store.detach('a@source');
    store.clear('a@source');
    expect(store.termsFor('b@source')['まひろ'], '真昼');
    expect(store.blockedFor('a@source'), {'みはり'});
    expect(store.membersOf('b@source'), {'b@source'});
  });

  test('independent import detaches only its comic from a shared table', () {
    final store = seed();
    store.importTerms(
      'b@source',
      {},
      shareWith: 'a@source',
      replace: true,
      preferImported: true,
    );
    store.importTerms(
      'b@source',
      {'もみじ': '红叶'},
      replace: true,
      preferImported: true,
    );
    expect(store.termsFor('a@source'), {'まひろ': '真寻', 'みはり': '美波里'});
    expect(store.membersOf('b@source'), {'b@source'});
  });

  test('external import can update the entire existing shared table', () {
    final store = seed();
    store.importTerms(
      'b@source',
      {},
      shareWith: 'a@source',
      replace: true,
      preferImported: true,
    );
    store.importTerms(
      'b@source',
      {'もみじ': '红叶'},
      replace: true,
      preferImported: true,
      independent: false,
    );
    expect(store.termsFor('a@source'), {'もみじ': '红叶'});
  });

  test('oversized and invalid imports leave all healthy data unchanged', () {
    final store = seed();
    final before = jsonEncode(store.toData());
    expect(
      () => store.importTerms(
        'b@source',
        {
          for (var i = 0; i <= ComicGlossaries.maxEntries; i++)
            'Name$i': '译名$i',
        },
        replace: true,
        preferImported: true,
      ),
      throwsFormatException,
    );
    expect(
      () => store.importTerms(
        'b@source',
        {'name': 'bad\nvalue'},
        replace: true,
        preferImported: true,
      ),
      throwsFormatException,
    );
    expect(jsonEncode(store.toData()), before);
  });

  test('learning at the limit never evicts imported or corrected names', () {
    final store = seed();
    final terms = {
      for (var i = 0; i < ComicGlossaries.maxEntries; i++) 'Name$i': '译名$i',
    };
    store.importTerms('a@source', terms, replace: true, preferImported: true);
    expect(store.learn('a@source', {'New': '新名'}), isFalse);
    expect(store.termsFor('a@source'), terms);
    expect(store.setTerm('a@source', 'New', '新名'), isFalse);
    expect(store.setTerm('a@source', 'Name0', '修正'), isTrue);
  });

  test(
    'large shared tables survive import backup restore export and detach',
    () {
      final store = seed();
      final terms = {for (var i = 0; i < 2000; i++) 'Name$i': '译名$i'};
      store.importTerms('a@source', terms, replace: true, preferImported: true);
      store.importTerms(
        'b@source',
        {},
        shareWith: 'a@source',
        replace: false,
        preferImported: true,
      );
      final restored = ComicGlossaries.fromData(
        jsonDecode(jsonEncode(store.toData())),
      );
      expect(restored.termsFor('b@source').length, 2002);
      expect(restored.termsFor('b@source')['Name1999'], '译名1999');
      expect(restored.membersOf('b@source'), {'a@source', 'b@source'});
      final exported = ComicGlossaries.fromData(
        restored.forComics({'b@source'}),
      );
      expect(exported.termsFor('b@source'), restored.termsFor('b@source'));
      expect(exported.membersOf('b@source'), {'b@source'});
      restored.detach('b@source');
      restored.removeTerm('b@source', 'Name1999', block: true);
      expect(restored.termsFor('a@source')['Name1999'], '译名1999');
    },
  );

  test(
    'legacy restore clears newer sharing while keeping the restored names',
    () {
      final store = seed();
      store.importTerms(
        'b@source',
        {},
        shareWith: 'a@source',
        replace: true,
        preferImported: true,
      );
      final restored = ComicGlossaries.fromData(
        ComicGlossaries.mergePreferences(store.toData(), {
          ComicGlossaries.termsKey: {
            'a@source': {'まひろ': '旧名'},
          },
        }, replace: true),
      );
      expect(restored.membersOf('a@source'), {'a@source'});
      expect(restored.termsFor('a@source'), {'まひろ': '旧名'});
    },
  );

  test('translation-only import keeps local names and links', () {
    final local = seed();
    final incoming = seed();
    incoming.importTerms(
      'b@source',
      {},
      shareWith: 'a@source',
      replace: true,
      preferImported: true,
    );
    incoming.importTerms(
      'new@source',
      {},
      shareWith: 'a@source',
      replace: true,
      preferImported: true,
    );
    final result = ComicGlossaries.fromData(
      ComicGlossaries.mergePreferences(
        local.toData(),
        incoming.toData(),
        replace: false,
      ),
    );
    expect(result.termsFor('b@source')['まひろ'], '真弘');
    expect(result.membersOf('a@source'), {'a@source'});
    expect(result.termsFor('new@source')['まひろ'], '真寻');
    expect(result.membersOf('new@source'), {'new@source'});
  });
}
