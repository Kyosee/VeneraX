import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/image_translation/translation_types.dart';
import 'package:venera/foundation/image_translation/translation_worker.dart';

Iterable<List<IntRect>> _orders(List<IntRect> boxes) sync* {
  yield boxes;
  yield boxes.reversed.toList();
  for (var i = 1; i < boxes.length; i++) {
    yield [...boxes.skip(i), ...boxes.take(i)];
  }
}

IntRect _transform(IntRect box, double scale, int offset, bool transpose) {
  final x1 = ((transpose ? box.top : box.left) * scale).round() + offset;
  final y1 = ((transpose ? box.left : box.top) * scale).round() + offset;
  final x2 = ((transpose ? box.bottom : box.right) * scale).round() + offset;
  final y2 = ((transpose ? box.right : box.bottom) * scale).round() + offset;
  return IntRect(x1, y1, x2, y2);
}

void main() {
  for (final scale in [.75, 1.0, 2.0, 4.0]) {
    for (final offset in [0, 37]) {
      for (final transpose in [false, true]) {
        final label = 'scale=$scale offset=$offset horizontal=$transpose';
        IntRect box(int l, int t, int r, int b) =>
            _transform(IntRect(l, t, r, b), scale, offset, transpose);
        final extent = (700 * scale).round() + offset;

        test(
          'a margin heading cannot bridge independent passages ($label)',
          () {
            final title = box(20, 20, 40, 360);
            final upper = box(60, 40, 80, 140);
            final lower = box(60, 220, 80, 320);
            for (final input in _orders([title, upper, lower])) {
              final groups = clusterOcrBoxes(input, extent, extent);
              expect(
                groups.any(
                  (group) => group.contains(upper) && group.contains(lower),
                ),
                isFalse,
              );
              expect(groups.expand((group) => group), unorderedEquals(input));
            }
          },
        );

        test('nearby fragments remain in reading order ($label)', () {
          final lines = [
            for (var i = 0; i < 8; i++) box(40, 20 + i * 20, 54, 35 + i * 20),
          ];
          for (final input in _orders(lines)) {
            final groups = clusterOcrBoxes(input, extent, extent);
            expect(groups, hasLength(1));
            expect(
              splitOcrCluster(groups.single).expand((group) => group),
              orderedEquals(lines),
            );
          }
        });

        test(
          'enclosed neighbours keep a shared outside heading separate ($label)',
          () {
            final first = box(40, 30, 60, 130);
            final second = box(80, 30, 100, 130);
            final title = box(30, 10, 110, 40);
            for (final input in _orders([first, second, title])) {
              final groups = clusterAllTextBoxes(
                input,
                [
                  [first],
                  [second],
                ],
                extent,
                extent,
              );
              expect(
                groups,
                unorderedEquals([
                  [first],
                  [second],
                  [title],
                ]),
              );
            }
          },
        );
      }

      test(
        'staggered horizontal word fragments read by row at $scale/$offset',
        () {
          final lines = [
            IntRect(20, 22, 80, 40),
            IntRect(85, 20, 145, 38),
            IntRect(25, 52, 95, 70),
            IntRect(100, 49, 145, 67),
          ].map((line) => _transform(line, scale, offset, false)).toList();
          for (final input in _orders(lines)) {
            expect(
              splitOcrCluster(input).expand((group) => group),
              orderedEquals(lines),
            );
          }
        },
      );

      test('mixed writing directions stay separate at $scale/$offset', () {
        final horizontal = _transform(
          IntRect(20, 20, 100, 34),
          scale,
          offset,
          false,
        );
        final vertical = _transform(
          IntRect(72, 16, 86, 90),
          scale,
          offset,
          false,
        );
        for (final input in _orders([horizontal, vertical])) {
          expect(
            clusterOcrBoxes(
              input,
              (200 * scale).round() + offset,
              (200 * scale).round() + offset,
            ),
            unorderedEquals([
              [horizontal],
              [vertical],
            ]),
          );
        }
      });
    }
  }
}
