import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:venera/foundation/tap_grid.dart';

void main() {
  test('nine physical cells use thirds with deterministic boundaries', () {
    const size = Size(300, 600);
    for (var row = 0; row < 3; row++) {
      for (var column = 0; column < 3; column++) {
        expect(
          tapGridIndex(Offset(column * 100 + 50, row * 200 + 100), size),
          row * 3 + column,
        );
      }
    }
    expect(tapGridIndex(Offset.zero, size), 0);
    expect(tapGridIndex(const Offset(100, 200), size), 4);
    expect(tapGridIndex(const Offset(200, 400), size), 8);
    expect(tapGridIndex(const Offset(299.9, 599.9), size), 8);
    expect(tapGridIndex(const Offset(300, 100), size), isNull);
    expect(tapGridIndex(const Offset(-1, 100), size), isNull);
    expect(tapGridIndex(const Offset(100, 600), size), isNull);
    expect(tapGridIndex(Offset.zero, Size.zero), isNull);
    expect(tapGridIndex(const Offset(double.nan, 0), size), isNull);
    expect(tapGridIndex(const Offset(450, 120), const Size(600, 300)), 5);
  });

  test('anti-accidental preset has only center toolbar and round-trips', () {
    final p = TapGridProfile.antiAccidental();
    expect(p.enabled, isTrue);
    expect(p.actions.where((a) => a == TapGridAction.none).length, 8);
    expect(p.actions[4], TapGridAction.toolbar);
    expect(TapGridProfile.parse(p.encode())!.actions, p.actions);
    final disabled = TapGridProfile.parse(p.withEnabled(false).encode())!;
    expect(disabled.enabled, isFalse);
    expect(disabled.actions, p.actions);
  });

  test(
    'invalid and legacy payloads are rejected and toolbar cannot be lost',
    () {
      final p = TapGridProfile.antiAccidental();
      for (final value in [
        null,
        '',
        false,
        123,
        <String>[],
        'on:prev',
        'on:none,none,none,none,none,none,none,none,none',
        p.encode().replaceFirst('none', 'unknown'),
      ]) {
        expect(TapGridProfile.parse(value), isNull);
      }
      expect(p.withAction(4, TapGridAction.none), isNull);
      final moved = p
          .withAction(0, TapGridAction.toolbar)!
          .withAction(4, TapGridAction.next)!;
      expect(moved.actions[0], TapGridAction.toolbar);
      expect(moved.actions[4], TapGridAction.next);
    },
  );

  test(
    'default layout follows physical reading direction and existing switch',
    () {
      final vertical = TapGridProfile.defaults('continuousTopToBottom');
      expect(vertical.actions[0], TapGridAction.prev);
      expect(vertical.actions[7], TapGridAction.next);
      expect(vertical.actions[4], TapGridAction.toolbar);
      final rtl = TapGridProfile.defaults('galleryRightToLeft');
      expect(rtl.actions[0], TapGridAction.next);
      expect(rtl.actions[8], TapGridAction.prev);
      final reverse = TapGridProfile.defaults(
        'galleryLeftToRight',
        reverse: true,
      );
      expect(reverse.actions[0], TapGridAction.next);
      expect(
        TapGridProfile.defaults('galleryLeftToRight', tapToTurn: false).actions,
        TapGridProfile.antiAccidental().actions,
      );
    },
  );
}
