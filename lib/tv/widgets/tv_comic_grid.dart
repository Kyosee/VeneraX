import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_comic_card.dart';

/// Sliver comic poster grid tuned for 10-foot D-pad navigation:
/// consistent portrait aspect ratio, left-edge return to navigation rail,
/// and reliable return-focus restoration.
class TvComicSliverGrid extends StatelessWidget {
  const TvComicSliverGrid({
    super.key,
    required this.items,
    required this.onActivate,
    required this.onMore,
    this.onItemFocused,
    this.onMoveLeftEdge,
    this.returnIdentity,
    this.returnFocusNode,
    this.firstCardFocusNode,
    this.onReturnCardBuilt,
  });

  final List<TvComicEntry> items;
  final ValueChanged<TvComicEntry> onActivate;
  final ValueChanged<TvComicEntry> onMore;
  final ValueChanged<TvComicEntry>? onItemFocused;
  final VoidCallback? onMoveLeftEdge;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final FocusNode? firstCardFocusNode;
  final VoidCallback? onReturnCardBuilt;

  @override
  Widget build(BuildContext context) {
    return SliverLayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.crossAxisExtent;
        final cols = (width / 196).floor().clamp(2, 7);
        const spacing = 18.0;
        final tileWidth = (width - spacing * (cols - 1)) / cols;
        final tileHeight = (tileWidth / 0.62).clamp(215.0, 315.0);
        // A focus node may only be attached once, so only the first match
        // receives the return node.
        final returnIndex = returnIdentity == null
            ? -1
            : items.indexWhere((e) => e.identity == returnIdentity);

        return SliverPadding(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: cols,
              mainAxisExtent: tileHeight,
              mainAxisSpacing: spacing,
              crossAxisSpacing: spacing,
            ),
            itemCount: items.length,
            findChildIndexCallback: (key) {
              if (key is! ValueKey) return null;
              final index = items.indexWhere((e) => e.identity == key.value);
              return index < 0 ? null : index;
            },
            itemBuilder: (context, index) {
              final item = items[index];
              final isReturn = index == returnIndex;
              if (isReturn) onReturnCardBuilt?.call();
              final node = isReturn
                  ? returnFocusNode
                  : (index == 0 ? firstCardFocusNode : null);
              final isLeftColumn = index % cols == 0;
              return TvComicCard(
                key: ValueKey(item.identity),
                focusNode: node,
                title: item.comic.title,
                subtitle: item.subtitleText,
                image: item.coverProvider,
                badge: item.badgeLabel,
                progressFraction: item.progressFraction,
                unavailable: !item.canRead,
                onFocused: () => onItemFocused?.call(item),
                onPressed: () => onActivate(item),
                onMore: () => onMore(item),
                onKeyEvent: (_, event) {
                  if (isLeftColumn &&
                      onMoveLeftEdge != null &&
                      (event is KeyDownEvent || event is KeyRepeatEvent) &&
                      event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                    onMoveLeftEdge!();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
              );
            },
          ),
        );
      },
    );
  }
}
