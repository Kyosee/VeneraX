import 'dart:ui';

enum TapGridAction { prev, next, toolbar, none }

/// One scoped setting stores both the mode and the nine actions atomically.
/// An empty or malformed value uses the original page-turn settings.
class TapGridProfile {
  TapGridProfile._(this.enabled, List<TapGridAction> actions)
    : actions = List.unmodifiable(actions);

  static const settingKey = 'tapZoneGrid';

  final bool enabled;
  final List<TapGridAction> actions;

  static TapGridProfile? parse(Object? value) {
    if (value is! String) return null;
    final parts = value.split(':');
    if (parts.length != 2 || (parts[0] != 'on' && parts[0] != 'off')) {
      return null;
    }
    final tokens = parts[1].split(',');
    if (tokens.length != 9) return null;
    final actions = <TapGridAction>[];
    for (final token in tokens) {
      final action = TapGridAction.values
          .where((a) => a.name == token)
          .firstOrNull;
      if (action == null) return null;
      actions.add(action);
    }
    if (!actions.contains(TapGridAction.toolbar)) return null;
    return TapGridProfile._(parts[0] == 'on', actions);
  }

  String encode() =>
      '${enabled ? 'on' : 'off'}:${actions.map((a) => a.name).join(',')}';

  TapGridProfile withEnabled(bool enabled) =>
      TapGridProfile._(enabled, actions);

  /// Refuse to remove the last way to open the reader toolbar.
  TapGridProfile? withAction(int index, TapGridAction action) {
    final edited = [...actions];
    edited[index] = action;
    if (!edited.contains(TapGridAction.toolbar)) return null;
    return TapGridProfile._(enabled, edited);
  }

  factory TapGridProfile.antiAccidental() => TapGridProfile._(
    true,
    List.generate(
      9,
      (index) => index == 4 ? TapGridAction.toolbar : TapGridAction.none,
    ),
  );

  /// Seeds an editable nine-cell approximation only after the user opts in.
  /// The old edge boundaries were 30%, not thirds; its 'none' means fallback.
  factory TapGridProfile.fromLegacyEdges({
    Object? top,
    Object? bottom,
    Object? left,
    Object? right,
  }) => TapGridProfile._(
    true,
    List.generate(9, (index) {
      final row = index ~/ 3;
      final column = index % 3;
      final candidates = [
        if (row == 0) top,
        if (row == 2) bottom,
        if (column == 0) left,
        if (column == 2) right,
      ];
      final action = candidates
          .where((value) => value != null && value != 'none')
          .firstOrNull;
      return switch (action) {
        'prev' => TapGridAction.prev,
        'next' => TapGridAction.next,
        _ => TapGridAction.toolbar,
      };
    }),
  );

  factory TapGridProfile.defaults(
    String mode, {
    bool tapToTurn = true,
    bool reverse = false,
  }) {
    if (!tapToTurn) return TapGridProfile.antiAccidental();
    final vertical = mode.endsWith('TopToBottom');
    final rtl = mode.endsWith('RightToLeft');
    return TapGridProfile._(
      true,
      List.generate(9, (index) {
        if (index == 4) return TapGridAction.toolbar;
        final row = index ~/ 3;
        final column = index % 3;
        // The primary reading axis takes precedence. Fill its middle strip
        // using the perpendicular axis, leaving just the center for controls.
        final previous = vertical
            ? (row == 1 ? column == 0 : row == 0)
            : (column == 1 ? row == 0 : (column == 0) != rtl);
        return previous != reverse ? TapGridAction.prev : TapGridAction.next;
      }),
    );
  }
}

/// Coordinates are local to the reader viewport, not to the screen or image.
int? tapGridIndex(Offset location, Size size) {
  if (!location.isFinite ||
      !size.isFinite ||
      size.isEmpty ||
      location.dx < 0 ||
      location.dy < 0 ||
      location.dx >= size.width ||
      location.dy >= size.height) {
    return null;
  }
  final col = (location.dx * 3 / size.width).floor().clamp(0, 2);
  final row = (location.dy * 3 / size.height).floor().clamp(0, 2);
  return row * 3 + col;
}
