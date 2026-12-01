import 'package:flutter/material.dart';
import 'package:venera/tv/theme/tv_focus.dart';

/// Standard 10-foot portrait comic poster card with focus halo, subtle scale,
/// source badge, reading progress bar, and TV-safe image resizing.
class TvComicCard extends StatelessWidget {
  const TvComicCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.onPressed,
    this.onMore,
    this.onFocused,
    this.onKeyEvent,
    this.image,
    this.badge,
    this.progressFraction,
    this.unavailable = false,
    this.focusNode,
    this.autofocus = false,
  });

  final String title;
  final String subtitle;
  final VoidCallback onPressed;
  final VoidCallback? onMore;
  final VoidCallback? onFocused;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final ImageProvider? image;
  final String? badge;
  final double? progressFraction;
  final bool unavailable;
  final FocusNode? focusNode;
  final bool autofocus;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final progress = progressFraction?.clamp(0.0, 1.0);

    return TvFocusSurface(
      focusNode: focusNode,
      autofocus: autofocus,
      onPressed: onPressed,
      onMore: onMore,
      onKeyEvent: onKeyEvent,
      onFocusChange: (focused) {
        if (focused) onFocused?.call();
      },
      borderRadius: 14,
      scale: 1.045,
      backgroundColor: colors.surfaceContainerLow,
      focusedBackgroundColor: colors.surfaceContainerHigh,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (image == null)
                  ColoredBox(
                    color: colors.surfaceContainer,
                    child: Center(
                      child: Icon(
                        unavailable
                            ? Icons.broken_image_outlined
                            : Icons.menu_book_outlined,
                        size: 38,
                        color: colors.onSurfaceVariant.withValues(alpha: 0.65),
                      ),
                    ),
                  )
                else
                  Image(
                    image: ResizeImage.resizeIfNeeded(320, null, image!),
                    fit: BoxFit.cover,
                    filterQuality: FilterQuality.medium,
                    errorBuilder: (_, _, _) => ColoredBox(
                      color: colors.surfaceContainer,
                      child: Center(
                        child: Icon(
                          Icons.menu_book_outlined,
                          size: 38,
                          color: colors.onSurfaceVariant.withValues(
                            alpha: 0.65,
                          ),
                        ),
                      ),
                    ),
                  ),
                // Subtle bottom scrim so badges and progress bar stay readable.
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  height: 36,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.55),
                        ],
                      ),
                    ),
                  ),
                ),
                if (badge != null && badge!.isNotEmpty)
                  Positioned(
                    top: 8,
                    left: 8,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.68),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Text(
                        badge!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                if (progress != null && progress > 0)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      height: 4,
                      color: Colors.black.withValues(alpha: 0.45),
                      alignment: Alignment.centerLeft,
                      child: FractionallySizedBox(
                        widthFactor: progress,
                        child: Container(color: colors.primary),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 9, 10, 9),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    height: 1.25,
                    fontWeight: FontWeight.w600,
                    color: unavailable
                        ? colors.onSurfaceVariant
                        : colors.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
