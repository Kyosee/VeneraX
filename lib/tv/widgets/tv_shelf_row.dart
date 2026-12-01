import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_comic_card.dart';

/// Horizontal 10-foot poster shelf row with smooth D-pad left-boundary handoff
/// to the left navigation rail and optional "View all" button.
class TvShelfRow extends StatelessWidget {
  const TvShelfRow({
    super.key,
    required this.title,
    required this.items,
    required this.onActivate,
    required this.onMore,
    this.onItemFocused,
    this.onMoveLeftEdge,
    this.onViewAll,
    this.viewAllLabel,
    this.returnIdentity,
    this.returnFocusNode,
    this.firstCardFocusNode,
    this.onReturnCardBuilt,
    this.cardWidth = 176,
    this.cardHeight = 278,
  });

  final String title;
  final List<TvComicEntry> items;
  final ValueChanged<TvComicEntry> onActivate;
  final ValueChanged<TvComicEntry> onMore;
  final ValueChanged<TvComicEntry>? onItemFocused;
  final VoidCallback? onMoveLeftEdge;
  final VoidCallback? onViewAll;
  final String? viewAllLabel;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final FocusNode? firstCardFocusNode;
  final VoidCallback? onReturnCardBuilt;
  final double cardWidth;
  final double cardHeight;

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) return const SizedBox.shrink();
    final colors = Theme.of(context).colorScheme;
    final viewHeight = MediaQuery.sizeOf(context).height;
    final effectiveHeight = (viewHeight * 0.40).clamp(216.0, cardHeight);
    final effectiveWidth = (effectiveHeight * 0.62).clamp(142.0, cardWidth);
    // A focus node may only be attached once, so only the first match
    // receives the return node.
    final returnIndex = returnIdentity == null
        ? -1
        : items.indexWhere((e) => e.identity == returnIdentity);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              if (onViewAll != null && viewAllLabel != null)
                TvFocusChip(
                  label: viewAllLabel!,
                  icon: Icons.arrow_forward_rounded,
                  onPressed: onViewAll,
                ),
            ],
          ),
        ),
        SizedBox(
          height: effectiveHeight + 22,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
            itemCount: items.length,
            // Cards keep their element (and focus) when a refresh reorders
            // the shelf, e.g. the comic just read jumping to the front.
            findItemIndexCallback: (key) {
              if (key is! ValueKey) return null;
              final index = items.indexWhere((e) => e.identity == key.value);
              return index < 0 ? null : index;
            },
            separatorBuilder: (_, _) => const SizedBox(width: 16),
            itemBuilder: (context, index) {
              final item = items[index];
              final isReturn = index == returnIndex;
              if (isReturn) onReturnCardBuilt?.call();
              final node = isReturn
                  ? returnFocusNode
                  : (index == 0 ? firstCardFocusNode : null);
              return SizedBox(
                key: ValueKey(item.identity),
                width: effectiveWidth,
                height: effectiveHeight,
                child: TvComicCard(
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
                    if (index == 0 &&
                        onMoveLeftEdge != null &&
                        (event is KeyDownEvent || event is KeyRepeatEvent) &&
                        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      onMoveLeftEdge!();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
              );
            },
          ),
        ),
        Divider(
          height: 16,
          color: colors.outlineVariant.withValues(alpha: 0.28),
        ),
      ],
    );
  }
}
