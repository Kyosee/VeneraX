import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class TvFocusCard extends StatefulWidget {
  const TvFocusCard({
    super.key,
    required this.child,
    required this.onPressed,
    this.onMore,
    this.focusNode,
    this.autofocus = false,
  });

  final Widget child;
  final VoidCallback onPressed;
  final VoidCallback? onMore;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  State<TvFocusCard> createState() => _TvFocusCardState();
}

class _TvFocusCardState extends State<TvFocusCard> {
  Timer? _hold;
  bool _focused = false;
  bool _pressed = false;
  bool _showedMore = false;

  bool _activation(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.space;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if ((event.logicalKey == LogicalKeyboardKey.contextMenu ||
            event.logicalKey == LogicalKeyboardKey.f10) &&
        widget.onMore != null) {
      if (event is KeyDownEvent) widget.onMore!();
      return KeyEventResult.handled;
    }
    if (!_activation(event.logicalKey)) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _pressed = true;
      _showedMore = false;
      _hold?.cancel();
      if (widget.onMore != null) {
        _hold = Timer(const Duration(milliseconds: 600), () {
          if (!mounted || !_focused || !_pressed) return;
          _showedMore = true;
          widget.onMore!();
        });
      }
    } else if (event is KeyUpEvent) {
      _hold?.cancel();
      final activate = _pressed && !_showedMore;
      _pressed = false;
      if (activate) widget.onPressed();
    }
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _hold?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onKeyEvent: _onKey,
      onFocusChange: (focused) {
        setState(() => _focused = focused);
        if (!focused) {
          _hold?.cancel();
          _pressed = false;
        } else {
          Scrollable.ensureVisible(
            context,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
            duration: const Duration(milliseconds: 120),
          );
        }
      },
      child: Semantics(
        button: true,
        onTap: widget.onPressed,
        onLongPress: widget.onMore,
        child: AnimatedContainer(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: _focused ? colors.primary : colors.outlineVariant,
              width: 3,
            ),
          ),
          padding: const EdgeInsets.all(2),
          child: Material(
            color: _focused
                ? colors.primaryContainer
                : colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(10),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              canRequestFocus: false,
              excludeFromSemantics: true,
              onTap: widget.onPressed,
              onLongPress: widget.onMore,
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
