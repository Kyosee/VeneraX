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

  test('default layouts cover all nine cells in every reading direction', () {
    const prev = TapGridAction.prev;
    const next = TapGridAction.next;
    const toolbar = TapGridAction.toolbar;
    const vertical = [prev, prev, prev, prev, toolbar, next, next, next, next];
    const ltr = [prev, prev, next, prev, toolbar, next, prev, next, next];
    const rtl = [next, prev, prev, next, toolbar, prev, next, next, prev];
    for (final (mode, expected) in [
      ('galleryTopToBottom', vertical),
      ('continuousTopToBottom', vertical),
      ('galleryLeftToRight', ltr),
      ('continuousLeftToRight', ltr),
      ('galleryRightToLeft', rtl),
      ('continuousRightToLeft', rtl),
    ]) {
      expect(TapGridProfile.defaults(mode).actions, expected, reason: mode);
      expect(
        TapGridProfile.defaults(mode, reverse: true).actions,
        expected.map(
          (action) => switch (action) {
            TapGridAction.prev => next,
            TapGridAction.next => prev,
            _ => action,
          },
        ),
        reason: '$mode (reverse)',
      );
      expect(
        TapGridProfile.defaults(mode, tapToTurn: false, reverse: true).actions,
        TapGridProfile.antiAccidental().actions,
        reason: '$mode (tap-to-turn off)',
      );
    }
  });

  test('legacy edge mapping keeps corner priority and none fallback', () {
    const prev = TapGridAction.prev;
    const next = TapGridAction.next;
    const toolbar = TapGridAction.toolbar;
    final profile = TapGridProfile.fromLegacyEdges(
      top: 'prev',
      bottom: 'none',
      left: 'next',
      right: 'prev',
    );
    expect(profile.enabled, isTrue);
    expect(profile.actions, [
      prev,
      prev,
      prev,
      next,
      toolbar,
      prev,
      next,
      toolbar,
      prev,
    ]);

    final inverse = TapGridProfile.fromLegacyEdges(
      top: 'none',
      bottom: 'next',
      left: 'prev',
      right: 'none',
    );
    expect(inverse.actions, [
      prev,
      toolbar,
      toolbar,
      prev,
      toolbar,
      toolbar,
      next,
      next,
      next,
    ]);
    expect(inverse.actions, isNot(contains(TapGridAction.none)));
  });

  test('legacy absent and unknown edges fall through to toolbar safely', () {
    const prev = TapGridAction.prev;
    const next = TapGridAction.next;
    const toolbar = TapGridAction.toolbar;
    final malformed = TapGridProfile.fromLegacyEdges(
      top: 'unknown',
      bottom: null,
      left: 'next',
      right: 'prev',
    );
    expect(malformed.actions, [
      toolbar,
      toolbar,
      toolbar,
      next,
      toolbar,
      prev,
      next,
      toolbar,
      prev,
    ]);
    final allFallback = TapGridProfile.fromLegacyEdges(
      top: 'none',
      bottom: null,
      left: 'none',
      right: null,
    );
    expect(allFallback.actions, List.filled(9, toolbar));
    expect(allFallback.actions, isNot(contains(TapGridAction.none)));
  });

  test('stored profiles are not changed to the new defaults', () {
    for (final enabled in ['on', 'off']) {
      final original =
          '$enabled:prev,prev,prev,toolbar,toolbar,toolbar,next,next,next';
      final profile = TapGridProfile.parse(original)!;
      expect(profile.encode(), original);
      expect(
        profile.actions.where((a) => a == TapGridAction.toolbar).length,
        3,
      );
      expect(profile.withEnabled(enabled == 'on').encode(), original);
    }
  });
}
