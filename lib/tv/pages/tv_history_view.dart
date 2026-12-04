import 'package:flutter/material.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/widgets/tv_comic_grid.dart';
import 'package:venera/utils/translations.dart';

/// TV-native date-grouped reading history grid.
class TvHistoryView extends StatefulWidget {
  const TvHistoryView({
    super.key,
    required this.contentFocusNode,
    required this.onMoveLeftEdge,
    required this.refreshSignal,
    this.returnIdentity,
    this.returnFocusNode,
    this.onRememberCard,
    this.onReturnCardBuilt,
  });

  final FocusNode contentFocusNode;
  final VoidCallback onMoveLeftEdge;
  final int refreshSignal;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final ValueChanged<TvComicEntry>? onRememberCard;
  final VoidCallback? onReturnCardBuilt;

  @override
  State<TvHistoryView> createState() => _TvHistoryViewState();
}

class _TvHistoryViewState extends State<TvHistoryView> {
  late Future<List<TvComicEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant TvHistoryView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _future = _load();
    }
  }

  Future<List<TvComicEntry>> _load() async {
    try {
      final all = await HistoryManager().getAllAsync();
      final items = await TvComicEntry.resolveAll(all);
      TvSyncDiagnostics.instance.record('view.history', {
        'read': all.length,
        'visible': items.length,
      });
      return items;
    } catch (e) {
      TvSyncDiagnostics.instance.failure('view.history', e);
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<List<TvComicEntry>>(
      future: _future,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TvFocusButton(
              autofocus: true,
              focusNode: widget.contentFocusNode,
              label: 'Retry'.tl,
              subtitle: 'Load failed'.tl,
              onPressed: () => setState(() => _future = _load()),
            ),
          );
        }
        final items = snapshot.data ?? const [];
        if (items.isEmpty) {
          return Center(
            child: Text(
              'No comics'.tl,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          );
        }

        final days = <DateTime, List<TvComicEntry>>{};
        for (final item in items) {
          final date = DateUtils.dateOnly(
            (item.comic as History).time.toLocal(),
          );
          (days[date] ??= []).add(item);
        }
        final today = DateUtils.dateOnly(DateTime.now());
        final yesterday = DateTime(today.year, today.month, today.day - 1);
        var assignedFirst = false;

        return CustomScrollView(
          slivers: [
            for (final entry in days.entries) ...[
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  child: Text(
                    entry.key == today
                        ? 'Today'.tl
                        : entry.key == yesterday
                        ? 'Yesterday'.tl
                        : MaterialLocalizations.of(
                            context,
                          ).formatFullDate(entry.key),
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              TvComicSliverGrid(
                items: entry.value,
                firstCardFocusNode: () {
                  if (assignedFirst) return null;
                  assignedFirst = true;
                  return widget.contentFocusNode;
                }(),
                returnIdentity: widget.returnIdentity,
                returnFocusNode: widget.returnFocusNode,
                onReturnCardBuilt: widget.onReturnCardBuilt,
                onMoveLeftEdge: widget.onMoveLeftEdge,
                onActivate: (item) {
                  if (item.canRead) {
                    TvComicActions.read(
                      context,
                      item,
                      onBeforeNavigate: () => widget.onRememberCard?.call(item),
                    );
                  } else {
                    TvComicActions.showCardMenu(
                      context,
                      item,
                      onMutated: () => setState(() => _future = _load()),
                    );
                  }
                },
                onMore: (item) => TvComicActions.showCardMenu(
                  context,
                  item,
                  onMutated: () => setState(() => _future = _load()),
                ),
              ),
            ],
          ],
        );
      },
    );
  }
}
