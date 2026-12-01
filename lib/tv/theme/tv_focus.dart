import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

bool isTvActivateKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.select ||
    key == LogicalKeyboardKey.enter ||
    key == LogicalKeyboardKey.numpadEnter ||
    key == LogicalKeyboardKey.space ||
    key == LogicalKeyboardKey.gameButtonA;

bool isTvMenuKey(LogicalKeyboardKey key) =>
    key == LogicalKeyboardKey.contextMenu ||
    key == LogicalKeyboardKey.f10 ||
    key == LogicalKeyboardKey.info ||
    key == LogicalKeyboardKey.guide;

/// Core 10-foot focusable surface used by cards, buttons, chips, and list rows.
///
/// Provides consistent scale + glow + ring feedback, hold-OK / Menu-key secondary
/// actions, centered viewport scrolling, and optional directional key hooks.
class TvFocusSurface extends StatefulWidget {
  const TvFocusSurface({
    super.key,
    required this.child,
    this.onPressed,
    this.onMore,
    this.onFocusChange,
    this.onKeyEvent,
    this.focusNode,
    this.autofocus = false,
    this.selected = false,
    this.enabled = true,
    this.borderRadius = 14,
    this.scale = 1.04,
    this.scrollAlignment = 0.42,
    this.backgroundColor,
    this.focusedBackgroundColor,
    this.selectedBackgroundColor,
    this.borderColor,
    this.padding = EdgeInsets.zero,
  });

  final Widget child;
  final VoidCallback? onPressed;
  final VoidCallback? onMore;
  final ValueChanged<bool>? onFocusChange;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool selected;
  final bool enabled;
  final double borderRadius;
  final double scale;
  final double scrollAlignment;
  final Color? backgroundColor;
  final Color? focusedBackgroundColor;
  final Color? selectedBackgroundColor;
  final Color? borderColor;
  final EdgeInsetsGeometry padding;

  @override
  State<TvFocusSurface> createState() => _TvFocusSurfaceState();
}

class _TvFocusSurfaceState extends State<TvFocusSurface> {
  Timer? _hold;
  bool _focused = false;
  bool _pressed = false;
  bool _showedMore = false;

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    final custom = widget.onKeyEvent?.call(node, event);
    if (custom == KeyEventResult.handled) return KeyEventResult.handled;
    if (!widget.enabled) return KeyEventResult.ignored;

    if (isTvMenuKey(event.logicalKey) && widget.onMore != null) {
      if (event is KeyDownEvent) widget.onMore!();
      return KeyEventResult.handled;
    }
    if (!isTvActivateKey(event.logicalKey)) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      _pressed = true;
      _showedMore = false;
      _hold?.cancel();
      if (widget.onMore != null) {
        _hold = Timer(const Duration(milliseconds: 550), () {
          if (!mounted || !_focused || !_pressed) return;
          _showedMore = true;
          widget.onMore!();
        });
      }
    } else if (event is KeyUpEvent) {
      _hold?.cancel();
      final activate = _pressed && !_showedMore;
      _pressed = false;
      if (activate) widget.onPressed?.call();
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
    final disableAnim = MediaQuery.disableAnimationsOf(context);
    final duration = disableAnim
        ? Duration.zero
        : const Duration(milliseconds: 130);

    final bg = _focused
        ? (widget.focusedBackgroundColor ?? colors.surfaceContainerHigh)
        : widget.selected
        ? (widget.selectedBackgroundColor ?? colors.primaryContainer)
        : (widget.backgroundColor ?? colors.surfaceContainerLow);

    final ringColor = _focused
        ? (widget.borderColor ?? colors.primary)
        : widget.selected
        ? colors.primary.withValues(alpha: 0.55)
        : colors.outlineVariant.withValues(alpha: 0.7);

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled,
      onKeyEvent: _handleKey,
      onFocusChange: (focused) {
        if (_focused != focused) {
          setState(() => _focused = focused);
        }
        widget.onFocusChange?.call(focused);
        if (!focused) {
          _hold?.cancel();
          _pressed = false;
        } else if (mounted) {
          Scrollable.ensureVisible(
            context,
            alignment: widget.scrollAlignment,
            alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
            duration: disableAnim
                ? Duration.zero
                : const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
          );
        }
      },
      child: Semantics(
        button: true,
        enabled: widget.enabled,
        selected: widget.selected,
        focused: _focused,
        onTap: widget.enabled ? widget.onPressed : null,
        onLongPress: widget.enabled ? widget.onMore : null,
        child: AnimatedScale(
          scale: _focused ? widget.scale : 1.0,
          duration: duration,
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(widget.borderRadius),
              border: Border.all(color: ringColor, width: _focused ? 2.5 : 1.0),
              boxShadow: _focused
                  ? [
                      BoxShadow(
                        color: colors.primary.withValues(alpha: 0.32),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ]
                  : const [],
            ),
            child: Material(
              color: bg,
              borderRadius: BorderRadius.circular(widget.borderRadius - 2),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                canRequestFocus: false,
                excludeFromSemantics: true,
                onTap: widget.enabled ? widget.onPressed : null,
                onLongPress: widget.enabled ? widget.onMore : null,
                child: Padding(padding: widget.padding, child: widget.child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

enum TvButtonVariant { primary, secondary, subtle, danger }

/// Large, unmistakable TV button with strong focus halo and zero ambiguity.
class TvFocusButton extends StatelessWidget {
  const TvFocusButton({
    super.key,
    required this.label,
    this.icon,
    this.subtitle,
    this.trailing,
    this.onPressed,
    this.focusNode,
    this.autofocus = false,
    this.variant = TvButtonVariant.secondary,
    this.selected = false,
    this.expand = false,
    this.onKeyEvent,
  });

  final String label;
  final IconData? icon;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onPressed;
  final FocusNode? focusNode;
  final bool autofocus;
  final TvButtonVariant variant;
  final bool selected;
  final bool expand;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final enabled = onPressed != null;

    final (bg, focusBg, fg) = switch (variant) {
      TvButtonVariant.primary => (
        colors.primary,
        colors.primary,
        colors.onPrimary,
      ),
      TvButtonVariant.danger => (
        colors.errorContainer,
        colors.error,
        colors.onErrorContainer,
      ),
      TvButtonVariant.subtle => (
        Colors.transparent,
        colors.surfaceContainerHigh,
        colors.onSurface,
      ),
      TvButtonVariant.secondary => (
        colors.surfaceContainer,
        colors.surfaceContainerHigh,
        colors.onSurface,
      ),
    };

    final effectiveFg = enabled
        ? fg
        : colors.onSurfaceVariant.withValues(alpha: 0.5);

    return TvFocusSurface(
      focusNode: focusNode,
      autofocus: autofocus,
      enabled: enabled,
      selected: selected,
      onPressed: onPressed,
      onKeyEvent: onKeyEvent,
      borderRadius: 12,
      scale: 1.03,
      backgroundColor: enabled ? bg : colors.surfaceContainerLow,
      focusedBackgroundColor: focusBg,
      borderColor: variant == TvButtonVariant.primary
          ? colors.onSurface
          : variant == TvButtonVariant.danger
          ? colors.error
          : colors.primary,
      padding: EdgeInsets.symmetric(
        horizontal: subtitle != null ? 18 : 16,
        vertical: subtitle != null ? 13 : 11,
      ),
      child: Row(
        mainAxisSize: expand ? MainAxisSize.max : MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 20, color: effectiveFg),
            const SizedBox(width: 10),
          ],
          if (expand)
            Expanded(child: _labelColumn(effectiveFg, colors))
          else
            Flexible(child: _labelColumn(effectiveFg, colors)),
          if (trailing != null) ...[const SizedBox(width: 10), trailing!],
        ],
      ),
    );
  }

  Widget _labelColumn(Color fg, ColorScheme colors) {
    if (subtitle == null) {
      return Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: fg),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 15,
            fontWeight: FontWeight.w600,
            color: fg,
          ),
        ),
        const SizedBox(height: 2),
        Text(
          subtitle!,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 12.5,
            color: variant == TvButtonVariant.primary
                ? fg.withValues(alpha: 0.85)
                : colors.onSurfaceVariant,
          ),
        ),
      ],
    );
  }
}

/// Compact pill chip for filters, folder tabs, and chapter groups on TV.
class TvFocusChip extends StatelessWidget {
  const TvFocusChip({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.autofocus = false,
    this.focusNode,
    this.onPressed,
    this.onKeyEvent,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final bool autofocus;
  final FocusNode? focusNode;
  final VoidCallback? onPressed;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return TvFocusSurface(
      focusNode: focusNode,
      autofocus: autofocus,
      selected: selected,
      onPressed: onPressed,
      onKeyEvent: onKeyEvent,
      borderRadius: 999,
      scale: 1.04,
      backgroundColor: colors.surfaceContainer,
      selectedBackgroundColor: colors.primaryContainer,
      focusedBackgroundColor: selected
          ? colors.primaryContainer
          : colors.surfaceContainerHigh,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(
              icon,
              size: 16,
              color: selected
                  ? colors.onPrimaryContainer
                  : colors.onSurfaceVariant,
            ),
            const SizedBox(width: 7),
          ],
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 14,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? colors.onPrimaryContainer : colors.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}
