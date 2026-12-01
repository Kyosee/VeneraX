import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/auto_page_turning.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/pages/reader/reader.dart' show ReaderMode;
import 'package:venera/tv/lan_server/tv_lan_protocol.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/widgets/tv_overlay_drawer.dart';
import 'package:venera/utils/translations.dart';

/// Translucent top & bottom On-Screen Display (OSD) overlay for the TV reader.
///
/// Replaces the old blocking [AlertDialog] + [DropdownButton] menu with a
/// cinema-style bar featuring an interactive D-pad page scrubber and quick
/// access to chapter selection, layout/mode settings, and auto page turning.
class TvReaderOsd extends StatefulWidget {
  const TvReaderOsd({
    super.key,
    required this.comicTitle,
    required this.chapterTitle,
    required this.currentPage,
    required this.maxPage,
    required this.isRtl,
    required this.hasPrevChapter,
    required this.hasNextChapter,
    required this.hasChapters,
    required this.autoPageTurning,
    required this.onClose,
    required this.onJumpToPage,
    required this.onPrevChapter,
    required this.onNextChapter,
    required this.onOpenChapters,
    required this.onOpenSettings,
    required this.onToggleAutoTurn,
  });

  final String comicTitle;
  final String? chapterTitle;
  final int currentPage;
  final int maxPage;
  final bool isRtl;
  final bool hasPrevChapter;
  final bool hasNextChapter;
  final bool hasChapters;
  final bool autoPageTurning;
  final VoidCallback onClose;
  final ValueChanged<int> onJumpToPage;
  final VoidCallback onPrevChapter;
  final VoidCallback onNextChapter;
  final VoidCallback onOpenChapters;
  final VoidCallback onOpenSettings;
  final VoidCallback onToggleAutoTurn;

  @override
  State<TvReaderOsd> createState() => _TvReaderOsdState();
}

class _TvReaderOsdState extends State<TvReaderOsd> {
  late int _previewPage = widget.currentPage;
  bool _scrubberFocused = false;

  @override
  void didUpdateWidget(covariant TvReaderOsd oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentPage != widget.currentPage) {
      _previewPage = widget.currentPage;
    }
  }

  void _stepPage(int delta) {
    final maxP = widget.maxPage.clamp(1, 999999);
    final next = (_previewPage + delta).clamp(1, maxP);
    if (next == _previewPage) return;
    setState(() => _previewPage = next);
    widget.onJumpToPage(next);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final now = DateTime.now();
    final clock =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    final maxP = widget.maxPage.clamp(1, 999999);
    final progress = maxP <= 1
        ? 1.0
        : ((_previewPage - 1) / (maxP - 1)).clamp(0.0, 1.0);

    // Own scope: the reader keeps its focus node underneath, which would
    // swallow autofocus and catch arrows leaving the bars.
    return FocusScope(
      child: Stack(
        children: [
          // Tap anywhere outside bars to dismiss
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: widget.onClose,
            ),
          ),
          // Top HUD bar
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(32, 20, 32, 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.88),
                    Colors.black.withValues(alpha: 0.52),
                    Colors.transparent,
                  ],
                ),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          widget.comicTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                        if (widget.chapterTitle != null &&
                            widget.chapterTitle!.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 3),
                            child: Text(
                              widget.chapterTitle!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.white.withValues(alpha: 0.78),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 16),
                  if (widget.autoPageTurning)
                    Container(
                      margin: const EdgeInsets.only(right: 12),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: colors.primary,
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        'Auto Page Turning'.tl,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: colors.onPrimary,
                        ),
                      ),
                    ),
                  Text(
                    '$_previewPage / $maxP   ·   $clock',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ),
          ),
          // Bottom interactive OSD bar
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: Container(
              padding: const EdgeInsets.fromLTRB(32, 26, 32, 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.bottomCenter,
                  end: Alignment.topCenter,
                  colors: [
                    Colors.black.withValues(alpha: 0.92),
                    Colors.black.withValues(alpha: 0.72),
                    Colors.transparent,
                  ],
                ),
              ),
              child: FocusTraversalGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Interactive D-pad page scrubber
                    Focus(
                      onFocusChange: (f) =>
                          setState(() => _scrubberFocused = f),
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final key = event.logicalKey;
                        if (key == LogicalKeyboardKey.arrowLeft ||
                            key == LogicalKeyboardKey.arrowRight) {
                          final step = event is KeyRepeatEvent ? 2 : 1;
                          final forward = widget.isRtl
                              ? key == LogicalKeyboardKey.arrowLeft
                              : key == LogicalKeyboardKey.arrowRight;
                          _stepPage(forward ? step : -step);
                          return KeyEventResult.handled;
                        }
                        if (isTvActivateKey(key)) {
                          widget.onClose();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: _scrubberFocused
                              ? Colors.white.withValues(alpha: 0.14)
                              : Colors.white.withValues(alpha: 0.06),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _scrubberFocused
                                ? colors.primary
                                : Colors.white.withValues(alpha: 0.14),
                            width: _scrubberFocused ? 2.2 : 1,
                          ),
                        ),
                        child: Row(
                          children: [
                            Text(
                              '$_previewPage',
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(999),
                                child: Directionality(
                                  textDirection: widget.isRtl
                                      ? TextDirection.rtl
                                      : TextDirection.ltr,
                                  child: LinearProgressIndicator(
                                    value: progress,
                                    minHeight: 8,
                                    backgroundColor: Colors.white.withValues(
                                      alpha: 0.22,
                                    ),
                                    valueColor: AlwaysStoppedAnimation(
                                      colors.primary,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 14),
                            Text(
                              '$maxP',
                              style: TextStyle(
                                fontSize: 14,
                                color: Colors.white.withValues(alpha: 0.78),
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    // Quick action buttons
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        if (widget.hasChapters)
                          TvFocusButton(
                            icon: Icons.skip_previous_rounded,
                            label: 'Previous Chapter'.tl,
                            onPressed: widget.hasPrevChapter
                                ? widget.onPrevChapter
                                : null,
                          ),
                        if (widget.hasChapters)
                          TvFocusButton(
                            icon: Icons.view_list_rounded,
                            label: 'Chapters'.tl,
                            onPressed: widget.onOpenChapters,
                          ),
                        TvFocusButton(
                          autofocus: true,
                          icon: Icons.tune_rounded,
                          label: 'Reading settings'.tl,
                          variant: TvButtonVariant.primary,
                          onPressed: widget.onOpenSettings,
                        ),
                        TvFocusButton(
                          icon: widget.autoPageTurning
                              ? Icons.pause_rounded
                              : Icons.play_arrow_rounded,
                          label:
                              (widget.autoPageTurning
                                      ? 'Stop'
                                      : 'Auto Page Turning')
                                  .tl,
                          onPressed: widget.onToggleAutoTurn,
                        ),
                        if (widget.hasChapters)
                          TvFocusButton(
                            icon: Icons.skip_next_rounded,
                            label: 'Next Chapter'.tl,
                            onPressed: widget.hasNextChapter
                                ? widget.onNextChapter
                                : null,
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Right-side TV drawer allowing direct chapter switching from inside the
/// reader. [order] lists the 1-based flat chapters to show, in reading order;
/// [groupOf] maps one to its 0-based group for grouped comics.
Future<int?> showTvReaderChaptersDrawer({
  required BuildContext context,
  required ComicChapters chapters,
  required List<int> order,
  required int currentChapter,
  int Function(int chapter)? groupOf,
}) {
  final titles = chapters.titles.toList();
  final groups = chapters.groups.toList();
  final rows = <({String? header, int chapter})>[];
  int? lastGroup;
  for (final chapter in order) {
    if (chapter < 1 || chapter > titles.length) continue;
    if (groupOf != null && groups.length > 1) {
      final group = groupOf(chapter);
      if (group != lastGroup && group >= 0 && group < groups.length) {
        rows.add((header: groups[group], chapter: 0));
        lastGroup = group;
      }
    }
    rows.add((header: null, chapter: chapter));
  }
  return showTvSideDrawer<int>(
    context: context,
    title: 'Chapters'.tl,
    subtitle: '${order.length}',
    maxWidth: 440,
    builder: (ctx) => _TvChapterList(
      rows: rows,
      titles: titles,
      currentChapter: currentChapter,
      onSelected: (chapter) => Navigator.of(ctx).pop(chapter),
    ),
  );
}

class _TvChapterList extends StatefulWidget {
  const _TvChapterList({
    required this.rows,
    required this.titles,
    required this.currentChapter,
    required this.onSelected,
  });

  final List<({String? header, int chapter})> rows;
  final List<String> titles;
  final int currentChapter;
  final ValueChanged<int> onSelected;

  @override
  State<_TvChapterList> createState() => _TvChapterListState();
}

class _TvChapterListState extends State<_TvChapterList> {
  // Fixed extent so the current chapter can be scrolled to before it is
  // built; a lazy list never builds (or autofocuses) an off-screen row.
  static const _rowExtent = 58.0;
  static const _rowGap = 8.0;

  late final int _focusRow = () {
    final active = widget.rows.indexWhere(
      (r) => r.header == null && r.chapter == widget.currentChapter,
    );
    return active >= 0
        ? active
        : widget.rows.indexWhere((r) => r.header == null);
  }();

  ScrollController? _controller;

  // Same spot the focused row's ensureVisible (alignment 0.42) settles on.
  ScrollController _controllerFor(double viewport) {
    return _controller ??= ScrollController(
      initialScrollOffset:
          (_focusRow * _rowExtent - 0.42 * (viewport - _rowExtent + _rowGap))
              .clamp(
                0.0,
                (widget.rows.length * _rowExtent - viewport).clamp(
                  0.0,
                  double.infinity,
                ),
              ),
    );
  }

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) => ListView.builder(
        controller: _controllerFor(constraints.maxHeight),
        itemExtent: _rowExtent,
        itemCount: widget.rows.length,
        itemBuilder: (context, index) {
          final row = widget.rows[index];
          if (row.header != null) {
            return Align(
              alignment: Alignment.bottomLeft,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 10),
                child: Text(
                  row.header!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            );
          }
          final active = row.chapter == widget.currentChapter;
          return Padding(
            padding: const EdgeInsets.only(bottom: _rowGap),
            child: TvFocusButton(
              autofocus: index == _focusRow,
              expand: true,
              selected: active,
              icon: active ? Icons.play_arrow_rounded : Icons.article_outlined,
              label: widget.titles[row.chapter - 1],
              onPressed: () => widget.onSelected(row.chapter),
            ),
          );
        },
      ),
    );
  }
}

/// Right-side TV reader settings drawer replacing the old AlertDialog + Dropdown.
Future<void> showTvReaderSettingsDrawer({
  required BuildContext context,
  required String comicTitle,
  required ReaderMode Function() getMode,
  required TvReaderLayoutMode Function() getLayout,
  required int Function() getPreload,
  required String Function() getAutoMode,
  required int Function() getAutoInterval,
  required int Function() getAutoScrollSpeed,
  required bool Function() getNightMode,
  required bool Function() getAutoTurning,
  required void Function(ReaderMode mode) onSetMode,
  required void Function(TvReaderLayoutMode layout) onSetLayout,
  required void Function(int preload) onSetPreload,
  required void Function(String mode) onSetAutoMode,
  required void Function(int interval) onSetAutoInterval,
  required void Function(int speed) onSetAutoScrollSpeed,
  required void Function(bool nightMode) onSetNightMode,
  required VoidCallback onToggleAutoTurn,
}) {
  return showTvSideDrawer<void>(
    context: context,
    title: 'Reading settings'.tl,
    subtitle: comicTitle,
    maxWidth: 460,
    builder: (ctx) {
      return StatefulBuilder(
        builder: (drawerCtx, refresh) {
          final mode = getMode();
          final layout = getLayout();
          final preload = getPreload();
          final isScrollAuto =
              mode.isContinuous && getAutoMode() == autoTurnModeScroll;
          final value = isScrollAuto ? getAutoScrollSpeed() : getAutoInterval();
          final minVal = isScrollAuto
              ? autoScrollSpeedMin
              : autoTurnIntervalMin;
          final maxVal = isScrollAuto
              ? autoScrollSpeedMax
              : autoTurnIntervalMax;
          final night = getNightMode();
          final turning = getAutoTurning();

          void adjust(int delta) {
            final next = (value + delta).clamp(minVal, maxVal);
            if (isScrollAuto) {
              onSetAutoScrollSpeed(next);
            } else {
              onSetAutoInterval(next);
            }
            refresh(() {});
          }

          return ListView(
            children: [
              _drawerSection(drawerCtx, 'TV screen layout'.tl),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final item in [
                    (TvReaderLayoutMode.fitPage, 'Fit page'),
                    if (mode.isGallery)
                      (TvReaderLayoutMode.doublePage, 'Double page'),
                    (TvReaderLayoutMode.fitWidth, 'Fit width'),
                  ])
                    TvFocusChip(
                      autofocus: item.$1 == layout,
                      label: item.$2.tl,
                      selected: layout == item.$1,
                      onPressed: () {
                        onSetLayout(item.$1);
                        refresh(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              _drawerSection(drawerCtx, 'Reading mode'.tl),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in ReaderMode.values)
                    TvFocusChip(
                      label: m.label.tl,
                      selected: mode == m,
                      onPressed: () {
                        onSetMode(m);
                        refresh(() {});
                      },
                    ),
                ],
              ),
              const SizedBox(height: 16),
              _drawerSection(drawerCtx, 'Number of images preloaded'.tl),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final n in const [0, 1, 2])
                    TvFocusChip(
                      label: '$n',
                      selected: preload == n,
                      onPressed: () {
                        onSetPreload(n);
                        refresh(() {});
                      },
                    ),
                ],
              ),
              if (mode.isContinuous) ...[
                const SizedBox(height: 16),
                _drawerSection(drawerCtx, 'Auto page turning mode'.tl),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TvFocusChip(
                      label: 'Page'.tl,
                      selected: !isScrollAuto,
                      onPressed: () {
                        onSetAutoMode(autoTurnModePage);
                        refresh(() {});
                      },
                    ),
                    TvFocusChip(
                      label: 'Scroll'.tl,
                      selected: isScrollAuto,
                      onPressed: () {
                        onSetAutoMode(autoTurnModeScroll);
                        refresh(() {});
                      },
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 16),
              _drawerSection(
                drawerCtx,
                '${(isScrollAuto ? "Auto scroll speed" : "Auto page turning interval").tl}: ${isScrollAuto ? "$value" : "${value}s"}',
              ),
              Row(
                children: [
                  Expanded(
                    child: TvFocusButton(
                      expand: true,
                      icon: Icons.remove_rounded,
                      label: 'Decrease'.tl,
                      onPressed: value <= minVal ? null : () => adjust(-1),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: TvFocusButton(
                      expand: true,
                      icon: Icons.add_rounded,
                      label: 'Increase'.tl,
                      onPressed: value >= maxVal ? null : () => adjust(1),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              TvFocusButton(
                expand: true,
                icon: Icons.dark_mode_outlined,
                label: 'Night mode'.tl,
                subtitle: night ? 'Enabled'.tl : 'Disabled'.tl,
                selected: night,
                onPressed: () {
                  onSetNightMode(!night);
                  refresh(() {});
                },
              ),
              const SizedBox(height: 14),
              TvFocusButton(
                expand: true,
                variant: TvButtonVariant.primary,
                icon: turning ? Icons.pause_rounded : Icons.play_arrow_rounded,
                label: (turning ? 'Stop' : 'Auto Page Turning').tl,
                onPressed: () {
                  onToggleAutoTurn();
                  Navigator.of(drawerCtx).pop();
                },
              ),
            ],
          );
        },
      );
    },
  );
}

Widget _drawerSection(BuildContext context, String label) => Padding(
  padding: const EdgeInsets.only(bottom: 8),
  child: Text(
    label,
    style: Theme.of(context).textTheme.titleMedium?.copyWith(
      color: Theme.of(context).colorScheme.onSurfaceVariant,
    ),
  ),
);
