part of 'settings_page.dart';

/// A single illustrative manga page behind the independent interactive grid.
class _TapGridComicBackdrop extends StatelessWidget {
  const _TapGridComicBackdrop({required this.colors});

  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/reader/tap_grid_preview.webp',
          fit: BoxFit.cover,
          excludeFromSemantics: true,
          filterQuality: FilterQuality.medium,
        ),
        // Keep controls clearly legible while retaining a continuous comic page.
        ColoredBox(
          color: colors.surface.withValues(
            alpha: colors.brightness == Brightness.dark ? 0.70 : 0.16,
          ),
        ),
      ],
    );
  }
}
