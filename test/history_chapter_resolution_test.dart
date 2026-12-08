import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/history.dart';

void main() {
  History history({String? id, int ep = 2, int? group, int page = 3}) =>
      History.fromMap({
        'chapter_id': id,
        'ep': ep,
        'chapter_group': group,
        'page': page,
      });

  test('stable chapter survives insertion, deletion and reversal', () {
    final saved = history(id: 'B');
    for (final ids in [
      ['A', 'B', 'C'],
      ['X', 'A', 'B', 'C'],
      ['B', 'C'],
      ['C', 'B', 'A'],
    ]) {
      final chapters = ComicChapters({for (final id in ids) id: id});
      expect(saved.resolveChapter(chapters), ids.indexOf('B') + 1);
      expect(saved.ep, 2);
      expect(saved.page, 3);
    }
  });

  test('ID determines flat position across group changes', () {
    final saved = history(id: 'B', ep: 1, group: 2);
    expect(
      saved.resolveChapter(
        const ComicChapters.grouped({
          'Moved': {'B': 'B', 'C': 'C'},
          'First': {'A': 'A'},
        }),
      ),
      1,
    );
    expect(saved.resolveChapter(const ComicChapters({'A': 'A', 'B': 'B'})), 2);
    expect(saved.group, 2);
  });

  test('missing or ambiguous known IDs never fall back to old position', () {
    final saved = history(id: 'B');
    expect(
      saved.resolveChapter(const ComicChapters({'A': 'A', 'C': 'C'})),
      isNull,
    );
    expect(
      saved.resolveChapter(
        const ComicChapters.grouped({
          'One': {'B': 'B'},
          'Two': {'B': 'B'},
        }),
      ),
      isNull,
    );
    expect(saved.resolveChapter(null), isNull);
    expect(saved.resolveChapter(const ComicChapters({})), isNull);
    expect(saved.page, 3);
  });

  test('legacy flat and grouped positions remain compatible', () {
    const chapters = ComicChapters.grouped({
      'One': {'A': 'A'},
      'Two': {'B': 'B', 'C': 'C'},
    });
    expect(history().resolveChapter(chapters), 2);
    expect(history(ep: 2, group: 2).resolveChapter(chapters), 3);
    for (final saved in [
      history(ep: 3, group: 2),
      history(group: 3),
      history(ep: -1),
    ]) {
      expect(saved.resolveChapter(chapters), isNull);
    }
    expect(history(ep: 4).resolveChapter(chapters), isNull);
    expect(history().resolveChapter(const ComicChapters({})), isNull);
  });

  test('fresh starts, chapterless comics and real zero IDs are distinct', () {
    expect(history(ep: 0, page: 0).resolveChapter(null), 0);
    expect(
      history(ep: 0, page: 0).resolveChapter(const ComicChapters({})),
      isNull,
    );
    expect(
      history(ep: 0, page: 0).resolveChapter(const ComicChapters({'A': 'A'})),
      0,
    );
    expect(history(ep: 1).resolveChapter(null), 1);
    expect(
      history(id: '0').resolveChapter(const ComicChapters({'0': 'First'})),
      1,
    );
    expect(history(id: '0').resolveChapter(null), isNull);
    expect(history(ep: -1).resolveChapter(null), isNull);
    expect(
      history(ep: -1, page: 0).resolveChapter(const ComicChapters({'A': 'A'})),
      isNull,
    );
    expect(history().chapterId, isNull);
  });
}
