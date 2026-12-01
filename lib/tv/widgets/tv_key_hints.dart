import 'package:flutter/material.dart';

class TvKeyHint {
  const TvKeyHint(this.keyLabel, this.actionLabel);
  final String keyLabel;
  final String actionLabel;
}

/// Subtle bottom bar showing contextual remote-control keycaps.
class TvKeyHintsBar extends StatelessWidget {
  const TvKeyHintsBar({super.key, required this.hints});

  final List<TvKeyHint> hints;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 16,
      runSpacing: 6,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final hint in hints)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: colors.outlineVariant),
                ),
                child: Text(
                  hint.keyLabel,
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: colors.onSurface,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Text(
                hint.actionLabel,
                style: TextStyle(
                  fontSize: 12.5,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
          ),
      ],
    );
  }
}
