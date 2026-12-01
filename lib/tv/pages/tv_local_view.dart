import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_comic_grid.dart';
import 'package:venera/utils/translations.dart';

/// TV-native Local Comics grid with sort controls and one-click file import.
class TvLocalView extends StatefulWidget {
  const TvLocalView({
    super.key,
    required this.contentFocusNode,
    required this.onMoveLeftEdge,
    required this.onImportComic,
    required this.importing,
    required this.refreshSignal,
    this.returnIdentity,
    this.returnFocusNode,
    this.onRememberCard,
    this.onReturnCardBuilt,
  });

  final FocusNode contentFocusNode;
  final VoidCallback onMoveLeftEdge;
  final VoidCallback onImportComic;
  final bool importing;
  final int refreshSignal;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final ValueChanged<TvComicEntry>? onRememberCard;
  final VoidCallback? onReturnCardBuilt;

  @override
  State<TvLocalView> createState() => _TvLocalViewState();
}

class _TvLocalViewState extends State<TvLocalView> {
  LocalSortType _sort = LocalSortType.defaultSort;
  late Future<List<TvComicEntry>> _future;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant TvLocalView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _future = _load();
    }
  }

  Future<List<TvComicEntry>> _load() =>
      TvComicEntry.resolveAll(App.local.getComics(_sort));

  @override
  Widget build(BuildContext context) {
    return CustomScrollView(
      slivers: [
        SliverToBoxAdapter(
          child: SizedBox(
            height: 52,
            child: ListView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
              children: [
                TvFocusChip(
                  focusNode: widget.contentFocusNode,
                  icon: Icons.file_open_outlined,
                  label: 'Import Comics'.tl,
                  onPressed: widget.importing ? null : widget.onImportComic,
                  onKeyEvent: (_, event) {
                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      widget.onMoveLeftEdge();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
                const SizedBox(width: 14),
                for (final option in const [
                  (LocalSortType.defaultSort, 'Default'),
                  (LocalSortType.lastRead, 'Last Read'),
                  (LocalSortType.name, 'Title'),
                  (LocalSortType.timeDesc, 'Newest'),
                ]) ...[
                  TvFocusChip(
                    label: option.$2.tl,
                    selected: _sort == option.$1,
                    onPressed: () {
                      setState(() {
                        _sort = option.$1;
                        _future = _load();
                      });
                    },
                  ),
                  const SizedBox(width: 10),
                ],
              ],
            ),
          ),
        ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        FutureBuilder<List<TvComicEntry>>(
          future: _future,
          builder: (context, snapshot) {
            if (!snapshot.hasData &&
                snapshot.connectionState != ConnectionState.done) {
              return const SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Center(child: CircularProgressIndicator()),
                ),
              );
            }
            final items = snapshot.data ?? const [];
            if (items.isEmpty) {
              return SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Text(
                    'No local comics'.tl,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              );
            }
            return TvComicSliverGrid(
              items: items,
              returnIdentity: widget.returnIdentity,
              returnFocusNode: widget.returnFocusNode,
              onReturnCardBuilt: widget.onReturnCardBuilt,
              onMoveLeftEdge: widget.onMoveLeftEdge,
              onActivate: (item) => TvComicActions.read(
                context,
                item,
                onBeforeNavigate: () => widget.onRememberCard?.call(item),
              ),
              onMore: (item) => TvComicActions.showCardMenu(context, item),
            );
          },
        ),
      ],
    );
  }
}
