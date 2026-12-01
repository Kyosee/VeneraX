import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:venera/tv/theme/tv_focus.dart';

void main() {
  testWidgets('remote click opens once and hold opens only the action menu', (
    tester,
  ) async {
    var opened = 0;
    var menus = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocusSurface(
            autofocus: true,
            onPressed: () => opened++,
            onMore: () => menus++,
            child: const Text('Book'),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(opened, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 650));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(opened, 1);
    expect(menus, 1);
    await tester.sendKeyEvent(LogicalKeyboardKey.contextMenu);
    expect(menus, 2);
  });

  testWidgets(
    'directional focus moves one item at a time and cancels a pending hold',
    (tester) async {
      final first = FocusNode();
      final second = FocusNode();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      var opened = 0;
      var menus = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Row(
              children: [
                TvFocusSurface(
                  focusNode: first,
                  autofocus: true,
                  onPressed: () => opened++,
                  onMore: () => menus++,
                  child: const SizedBox(width: 150, height: 180),
                ),
                TvFocusSurface(
                  focusNode: second,
                  onPressed: () => opened++,
                  child: const SizedBox(width: 150, height: 180),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      expect(first.hasFocus, isTrue);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump(const Duration(milliseconds: 700));
      await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
      expect(second.hasFocus, isTrue);
      expect(opened, 0);
      expect(menus, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(opened, 1);
    },
  );

  testWidgets('disabled surfaces cannot take focus or activate', (
    tester,
  ) async {
    final node = FocusNode();
    addTearDown(node.dispose);
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: TvFocusSurface(
            focusNode: node,
            enabled: false,
            onPressed: () => opened++,
            child: const Text('Locked'),
          ),
        ),
      ),
    );
    node.requestFocus();
    await tester.pump();
    expect(node.hasFocus, isFalse);
    await tester.tap(find.text('Locked'));
    expect(opened, 0);
  });
}
