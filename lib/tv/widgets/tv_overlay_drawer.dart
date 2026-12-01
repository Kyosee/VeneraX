import 'package:flutter/material.dart';
import 'package:venera/tv/theme/tv_focus.dart';

class TvSheetAction {
  const TvSheetAction({
    required this.label,
    required this.icon,
    required this.onSelected,
    this.subtitle,
    this.destructive = false,
  });

  final String label;
  final IconData icon;
  final String? subtitle;
  final bool destructive;
  final VoidCallback onSelected;
}

/// Right-aligned 10-foot drawer overlay for contextual comic actions, folder
/// selection, or reader drawers. Keeps focus cleanly trapped inside until closed.
Future<T?> showTvSideDrawer<T>({
  required BuildContext context,
  required String title,
  String? subtitle,
  required WidgetBuilder builder,
  double maxWidth = 420,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    transitionDuration: const Duration(milliseconds: 160),
    pageBuilder: (dialogContext, _, _) {
      final colors = Theme.of(dialogContext).colorScheme;
      final size = MediaQuery.sizeOf(dialogContext);
      final width = (size.width * 0.42).clamp(300.0, maxWidth);
      return Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: colors.surfaceContainerLow,
          elevation: 24,
          shape: RoundedRectangleBorder(
            borderRadius: const BorderRadius.horizontal(
              left: Radius.circular(22),
            ),
            side: BorderSide(color: colors.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: SizedBox(
            width: width,
            height: double.infinity,
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(dialogContext).textTheme.titleLarge,
                    ),
                    if (subtitle != null && subtitle.isNotEmpty) ...[
                      const SizedBox(height: 6),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(dialogContext).textTheme.bodySmall,
                      ),
                    ],
                    const SizedBox(height: 16),
                    const Divider(height: 1),
                    const SizedBox(height: 14),
                    Expanded(child: builder(dialogContext)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (_, animation, _, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
      );
      return SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(1, 0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      );
    },
  );
}

/// Shows a clean TV right-side action list for a comic card or toolbar item.
Future<void> showTvActionSheet({
  required BuildContext context,
  required String title,
  String? subtitle,
  required List<TvSheetAction> actions,
}) async {
  final chosen = await showTvSideDrawer<TvSheetAction>(
    context: context,
    title: title,
    subtitle: subtitle,
    builder: (ctx) => ListView.separated(
      itemCount: actions.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (_, index) {
        final act = actions[index];
        return TvFocusButton(
          autofocus: index == 0,
          expand: true,
          label: act.label,
          subtitle: act.subtitle,
          icon: act.icon,
          variant: act.destructive
              ? TvButtonVariant.danger
              : TvButtonVariant.secondary,
          onPressed: () => Navigator.of(ctx).pop(act),
        );
      },
    ),
  );
  // The card may have left the list while the sheet was open.
  if (chosen == null || !context.mounted) return;
  chosen.onSelected();
}

/// Centered high-contrast TV confirmation dialog with unmistakable button focus.
Future<bool> showTvConfirmDialog({
  required BuildContext context,
  required String title,
  required String message,
  required String confirmLabel,
  required String cancelLabel,
  bool autofocusConfirm = false,
  bool destructive = false,
}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: Text(title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 520),
          child: SingleChildScrollView(
            child: Text(message, style: Theme.of(ctx).textTheme.bodyLarge),
          ),
        ),
        actionsPadding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
        actions: [
          TvFocusButton(
            autofocus: !autofocusConfirm,
            label: cancelLabel,
            variant: TvButtonVariant.secondary,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          const SizedBox(width: 8),
          TvFocusButton(
            autofocus: autofocusConfirm,
            label: confirmLabel,
            variant: destructive
                ? TvButtonVariant.danger
                : TvButtonVariant.primary,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      );
    },
  );
  return res == true;
}
