import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/utils/translations.dart';

enum TvDestination {
  home('Home', Icons.home_outlined, Icons.home_rounded),
  favorites(
    'Favorites',
    Icons.bookmark_outline_rounded,
    Icons.bookmark_rounded,
  ),
  webdav('WebDAV Library', Icons.cloud_outlined, Icons.cloud_rounded),
  local('Local comics', Icons.folder_outlined, Icons.folder_rounded),
  history('History', Icons.history_rounded, Icons.history_rounded),
  settings('Settings', Icons.settings_outlined, Icons.settings_rounded);

  const TvDestination(this.label, this.icon, this.activeIcon);
  final String label;
  final IconData icon;
  final IconData activeIcon;
}

/// Left-docked 10-foot navigation rail with smooth expand/collapse on narrow
/// viewports, full D-pad boundary control, and instant tab focus previews.
class TvNavRail extends StatelessWidget {
  const TvNavRail({
    super.key,
    required this.selected,
    required this.focused,
    required this.focusNodes,
    required this.onSelect,
    required this.onEnterContent,
    required this.onRailFocusChanged,
  });

  final TvDestination selected;
  final bool focused;
  final List<FocusNode> focusNodes;
  final ValueChanged<TvDestination> onSelect;
  final VoidCallback onEnterContent;
  final ValueChanged<bool> onRailFocusChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final alwaysExpanded = screenWidth >= 960;
    final expanded = alwaysExpanded || focused;
    final width = expanded ? (screenWidth < 800 ? 156.0 : 194.0) : 72.0;

    return Focus(
      canRequestFocus: false,
      onFocusChange: onRailFocusChanged,
      child: AnimatedContainer(
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        width: width,
        decoration: BoxDecoration(
          color: colors.surfaceContainerLow,
          border: Border(
            right: BorderSide(
              color: colors.outlineVariant.withValues(alpha: 0.8),
            ),
          ),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 16),
        // Labels follow the animated width so expanding never overflows.
        child: LayoutBuilder(
          builder: (context, constraints) {
            final showLabels = expanded && constraints.maxWidth >= 110;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 4, 8, 18),
                  child: Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: colors.primary,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          'V',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                            color: colors.onPrimary,
                          ),
                        ),
                      ),
                      if (showLabels) ...[
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'VeneraX TV',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: colors.onSurface,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                Expanded(
                  child: ListView.separated(
                    itemCount: TvDestination.values.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 6),
                    itemBuilder: (context, index) {
                      final dest = TvDestination.values[index];
                      final isSelected = dest == selected;
                      return TvFocusSurface(
                        focusNode: focusNodes[index],
                        autofocus: dest == TvDestination.home,
                        selected: isSelected,
                        borderRadius: 12,
                        scale: 1.02,
                        backgroundColor: Colors.transparent,
                        selectedBackgroundColor: colors.primaryContainer,
                        focusedBackgroundColor: isSelected
                            ? colors.primaryContainer
                            : colors.surfaceContainerHigh,
                        padding: EdgeInsets.symmetric(
                          horizontal: showLabels ? 12 : 0,
                          vertical: 11,
                        ),
                        onFocusChange: (hasFocus) {
                          if (hasFocus && selected != dest) {
                            onSelect(dest);
                          }
                        },
                        onPressed: () {
                          // A tap on another tab only selects it: its view is not
                          // built yet, so entering now would focus the old one.
                          if (dest != selected) {
                            onSelect(dest);
                            focusNodes[index].requestFocus();
                            return;
                          }
                          onEnterContent();
                        },
                        onKeyEvent: (_, event) {
                          if (event is! KeyDownEvent &&
                              event is! KeyRepeatEvent) {
                            return KeyEventResult.ignored;
                          }
                          final key = event.logicalKey;
                          if (key == LogicalKeyboardKey.arrowRight) {
                            onEnterContent();
                            return KeyEventResult.handled;
                          }
                          if (key == LogicalKeyboardKey.arrowUp) {
                            if (index > 0) {
                              focusNodes[index - 1].requestFocus();
                            }
                            return KeyEventResult.handled;
                          }
                          if (key == LogicalKeyboardKey.arrowDown) {
                            if (index < focusNodes.length - 1) {
                              focusNodes[index + 1].requestFocus();
                            }
                            return KeyEventResult.handled;
                          }
                          if (key == LogicalKeyboardKey.arrowLeft) {
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: Row(
                          mainAxisAlignment: showLabels
                              ? MainAxisAlignment.start
                              : MainAxisAlignment.center,
                          children: [
                            Icon(
                              isSelected ? dest.activeIcon : dest.icon,
                              size: 22,
                              color: isSelected
                                  ? colors.onPrimaryContainer
                                  : colors.onSurfaceVariant,
                            ),
                            if (showLabels) ...[
                              const SizedBox(width: 12),
                              Expanded(
                                child: Text(
                                  dest.label.tl,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: isSelected
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                    color: isSelected
                                        ? colors.onPrimaryContainer
                                        : colors.onSurface,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}
