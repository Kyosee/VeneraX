part of 'components.dart';

enum DialogTone { info, confirm, danger, success, error, progress }

class _DialogActions extends InheritedWidget {
  const _DialogActions({required super.child});

  @override
  bool updateShouldNotify(_DialogActions oldWidget) => false;
}

class _FeedbackColors {
  const _FeedbackColors(this.dark);

  final bool dark;

  Color get surface => Color(dark ? 0xff202530 : 0xffffffff);
  Color get soft => Color(dark ? 0xff292f3d : 0xfff4f6fa);
  Color get ink => Color(dark ? 0xffeef1f8 : 0xff202a3b);
  Color get muted => Color(dark ? 0xffb3bed0 : 0xff58677d);
  Color get line => Color(dark ? 0xff3b4454 : 0xffdfe5ee);
  Color get accent => Color(dark ? 0xffa9bcff : 0xff4265db);
  Color get onAccent => Color(dark ? 0xff1b2b56 : 0xffffffff);
  Color get danger => Color(dark ? 0xffffadb6 : 0xffb13b47);
  Color get onDanger => Color(dark ? 0xff521722 : 0xffffffff);
  Color get toast => Color(dark ? 0xffe2e8f4 : 0xff263145);
  Color get toastInk => Color(dark ? 0xff202a3b : 0xffffffff);
  Color get toastAction => Color(dark ? 0xff2547ad : 0xffc5d3ff);

  (IconData, Color, Color) mark(DialogTone tone) {
    final accentSoft = Color(dark ? 0xff2f3c5d : 0xffedf2ff);
    final dangerSoft = Color(dark ? 0xff492f39 : 0xfffbeef0);
    return switch (tone) {
      DialogTone.info => (Icons.info_outline_rounded, accent, accentSoft),
      DialogTone.confirm => (Icons.help_outline_rounded, accent, accentSoft),
      DialogTone.progress => (Icons.downloading_rounded, accent, accentSoft),
      DialogTone.danger => (Icons.delete_outline_rounded, danger, dangerSoft),
      DialogTone.error => (Icons.error_outline_rounded, danger, dangerSoft),
      DialogTone.success => (
        Icons.check_circle_outline_rounded,
        Color(dark ? 0xff87d5b8 : 0xff1e765e),
        Color(dark ? 0xff243e39 : 0xffe8f5ef),
      ),
    };
  }
}

class DialogDetails extends StatelessWidget {
  const DialogDetails({super.key, required this.entries, this.icon});

  final Map<String, String> entries;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final colors = _FeedbackColors(context.isDarkMode);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: colors.soft,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        spacing: 6,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in entries.entries)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 12,
              runSpacing: 3,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    if (icon != null) Icon(icon, color: colors.muted, size: 16),
                    Flexible(
                      child: Text(
                        entry.key,
                        style: TextStyle(fontSize: 12, color: colors.muted),
                      ),
                    ),
                  ],
                ),
                SelectableText(
                  entry.value,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: colors.ink,
                  ),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class ContentDialog extends StatelessWidget {
  const ContentDialog({
    super.key,
    this.title,
    required this.content,
    this.dismissible = true,
    this.actions = const [],
    this.compact = false,
    this.tone = DialogTone.info,
    this.icon,
  });

  final String? title;
  final Widget content;
  final List<Widget> actions;
  final bool dismissible;
  final bool compact;
  final DialogTone tone;
  final IconData? icon;

  static Color barrierColor(Brightness brightness) =>
      brightness == Brightness.dark
      ? const Color(0x85050912)
      : const Color(0x3b29364f);

  static void close<T>(BuildContext context, [T? result]) {
    if (!context.mounted) return;
    final route = ModalRoute.of<T>(context);
    if (route == null || !route.isActive) return;
    if (route.isCurrent) {
      route.navigator!.pop<T>(result);
    } else {
      route.navigator!.removeRoute<T>(route, result);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = _FeedbackColors(context.isDarkMode);
    final narrow = context.width <= 365;
    final inset = narrow ? 12.0 : 20.0;
    final padding = compact ? (narrow ? 19.0 : 24.0) : 16.0;
    final (symbol, foreground, background) = colors.mark(tone);
    final mark = Container(
      width: compact ? 44 : 36,
      height: compact ? 44 : 36,
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(compact ? 13 : 10),
      ),
      child: Icon(icon ?? symbol, color: foreground, size: compact ? 26 : 21),
    );
    final heading = Semantics(
      namesRoute: true,
      header: true,
      child: Text(
        title ?? '',
        style: theme.textTheme.titleLarge?.copyWith(
          fontWeight: FontWeight.w600,
          fontSize: compact && !narrow ? 23 : 21,
          height: 1.35,
          color: colors.ink,
        ),
      ),
    );
    final destructive = tone == DialogTone.danger;
    final buttonShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(9),
    );
    final buttonStyle = TextButton.styleFrom(
      minimumSize: const Size(72, 44),
      shape: buttonShape,
      padding: EdgeInsets.symmetric(horizontal: narrow ? 12 : 16, vertical: 8),
      textStyle: theme.textTheme.labelLarge?.copyWith(
        fontWeight: FontWeight.w600,
      ),
    );
    final secondaryStyle = buttonStyle.merge(
      OutlinedButton.styleFrom(
        foregroundColor: colors.ink,
        side: BorderSide(color: colors.line),
      ),
    );
    return Dialog(
      insetPadding: EdgeInsets.symmetric(horizontal: inset, vertical: 16),
      constraints: BoxConstraints(maxWidth: compact ? 396 : 600),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      elevation: 0,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: EdgeInsets.all(padding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (title != null || icon != null) ...[
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  mark,
                  if (!compact && title != null) ...[
                    const SizedBox(width: 12),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(top: 3),
                        child: heading,
                      ),
                    ),
                  ] else
                    const Spacer(),
                  if (dismissible)
                    IconButton(
                      tooltip: MaterialLocalizations.of(
                        context,
                      ).closeButtonTooltip,
                      style: IconButton.styleFrom(
                        minimumSize: const Size.square(44),
                        foregroundColor: colors.muted,
                      ),
                      icon: const Icon(Icons.close, size: 19),
                      onPressed: context.pop,
                    ),
                ],
              ),
              if (compact && title != null) ...[
                const SizedBox(height: 14),
                heading,
              ],
              SizedBox(height: compact ? 7 : 14),
            ],
            DefaultTextStyle.merge(
              style: TextStyle(fontSize: 14, height: 1.65, color: colors.muted),
              child: content,
            ),
            if (actions.isNotEmpty) ...[
              SizedBox(height: narrow ? 18 : 22),
              Theme(
                data: theme.copyWith(
                  filledButtonTheme: FilledButtonThemeData(
                    style: buttonStyle.merge(
                      FilledButton.styleFrom(
                        backgroundColor: destructive
                            ? colors.danger
                            : colors.accent,
                        foregroundColor: destructive
                            ? colors.onDanger
                            : colors.onAccent,
                      ),
                    ),
                  ),
                  outlinedButtonTheme: OutlinedButtonThemeData(
                    style: secondaryStyle,
                  ),
                  textButtonTheme: TextButtonThemeData(style: secondaryStyle),
                ),
                child: _DialogActions(
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 8,
                    children: actions,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
