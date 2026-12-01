import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/webdav_library_store.dart';
import 'package:venera/tv/pages/tv_lan_config_page.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/widgets/tv_nav_rail.dart';
import 'package:venera/tv/widgets/tv_shelf_row.dart';
import 'package:venera/utils/data_sync.dart';
import 'package:venera/utils/translations.dart';

class _HomeData {
  const _HomeData({
    required this.recent,
    required this.later,
    required this.favorites,
    required this.local,
    required this.libraries,
  });

  final List<TvComicEntry> recent;
  final List<TvComicEntry> later;
  final List<TvComicEntry> favorites;
  final List<TvComicEntry> local;
  final List<WebdavLibraryConfig> libraries;

  bool get isEmpty =>
      recent.isEmpty &&
      later.isEmpty &&
      favorites.isEmpty &&
      local.isEmpty &&
      libraries.isEmpty;
}

/// TV Home view featuring a dynamic focused-item Hero Preview banner and
/// multi-row horizontal shelves (Continue reading, Read later, Recent
/// favorites, WebDAV libraries, Local comics).
class TvHomeView extends StatefulWidget {
  const TvHomeView({
    super.key,
    required this.contentFocusNode,
    required this.onMoveLeftEdge,
    required this.onNavigateTo,
    required this.onOpenWebdavLibrary,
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
  final ValueChanged<TvDestination> onNavigateTo;
  final ValueChanged<String> onOpenWebdavLibrary;
  final VoidCallback onImportComic;
  final bool importing;
  final int refreshSignal;
  final (dynamic, String)? returnIdentity;
  final FocusNode? returnFocusNode;
  final ValueChanged<TvComicEntry>? onRememberCard;
  final VoidCallback? onReturnCardBuilt;

  @override
  State<TvHomeView> createState() => _TvHomeViewState();
}

class _TvHomeViewState extends State<TvHomeView> {
  late Future<_HomeData> _future;
  // Kept outside setState so moving focus only rebuilds the banner.
  final ValueNotifier<TvComicEntry?> _hero = ValueNotifier(null);
  String? _openedShelf;

  @override
  void initState() {
    super.initState();
    _future = _load();
  }

  @override
  void didUpdateWidget(covariant TvHomeView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      _future = _load();
    }
  }

  @override
  void dispose() {
    _hero.dispose();
    super.dispose();
  }

  Future<_HomeData> _load() async {
    final favMgr = LocalFavoritesManager();
    final recentFuture = TvComicEntry.resolveAll(
      HistoryManager().getRecent().take(20),
      readableOnly: true,
    );
    final laterFuture = TvComicEntry.resolveAll(
      ReadLaterManager().getRecent(20),
    );
    final favComics = await favMgr.getComicsInAsync(favMgr.folderNames);
    final favFuture = TvComicEntry.resolveAll(favComics.take(20));
    final localFuture = TvComicEntry.resolveAll(
      App.local.getComics(LocalSortType.defaultSort).take(20),
    );
    final results = await Future.wait([
      recentFuture,
      laterFuture,
      favFuture,
      localFuture,
    ]);
    final data = _HomeData(
      recent: results[0],
      later: results[1],
      favorites: results[2],
      local: results[3],
      libraries: WebdavLibraryStore.visible(),
    );
    // Point the banner at the fresh entry so progress text stays current.
    final current = _hero.value?.identity;
    _hero.value =
        (current == null
            ? null
            : [
                ...data.recent,
                ...data.later,
                ...data.favorites,
                ...data.local,
              ].where((e) => e.identity == current).firstOrNull) ??
        data.recent.firstOrNull ??
        data.favorites.firstOrNull ??
        data.local.firstOrNull ??
        data.later.firstOrNull;
    return data;
  }

  void _remember(TvComicEntry item, String shelf) {
    _openedShelf = shelf;
    widget.onRememberCard?.call(item);
  }

  void _open(
    TvComicEntry item, {
    required bool preferDetails,
    required String shelf,
  }) {
    if (preferDetails && item.canOpenDetails) {
      TvComicActions.openDetails(
        context,
        item,
        onBeforeNavigate: () => _remember(item, shelf),
      );
    } else if (item.canRead) {
      TvComicActions.read(
        context,
        item,
        onBeforeNavigate: () => _remember(item, shelf),
      );
    } else {
      _showMenu(item, shelf);
    }
  }

  void _showMenu(TvComicEntry item, String shelf) {
    TvComicActions.showCardMenu(
      context,
      item,
      onBeforeNavigate: () => _remember(item, shelf),
    );
  }

  void _onFocusEntry(TvComicEntry entry) {
    if (_hero.value?.identity != entry.identity) {
      _hero.value = entry;
    }
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<_HomeData>(
      future: _future,
      builder: (context, snapshot) {
        if (!snapshot.hasData &&
            snapshot.connectionState != ConnectionState.done) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: TvFocusButton(
              focusNode: widget.contentFocusNode,
              icon: Icons.refresh_rounded,
              label: 'Retry'.tl,
              variant: TvButtonVariant.primary,
              onPressed: () => setState(() => _future = _load()),
            ),
          );
        }
        final data = snapshot.requireData;
        if (data.isEmpty) {
          return _buildEmptyWelcome(context);
        }

        var assignedFirst = false;
        FocusNode? claimFirstNode() {
          if (assignedFirst) return null;
          assignedFirst = true;
          return widget.contentFocusNode;
        }

        // The same comic often sits on several shelves; hand the return node
        // to the shelf it was opened from, else the first one holding it.
        final returnIdentity = widget.returnIdentity;
        String? returnShelf;
        if (returnIdentity != null) {
          final shelves = {
            'recent': data.recent,
            'later': data.later,
            'favorites': data.favorites,
            'local': data.local,
          };
          bool holds(String shelf) =>
              shelves[shelf]!.any((e) => e.identity == returnIdentity);
          returnShelf = _openedShelf != null && holds(_openedShelf!)
              ? _openedShelf
              : shelves.keys.where(holds).firstOrNull;
        }
        (dynamic, String)? returnFor(String shelf) =>
            shelf == returnShelf ? returnIdentity : null;

        final compactHeight = MediaQuery.sizeOf(context).height < 520;

        return ListView(
          padding: const EdgeInsets.only(bottom: 24),
          children: [
            if (!compactHeight)
              ValueListenableBuilder<TvComicEntry?>(
                valueListenable: _hero,
                builder: (context, hero, _) => hero == null
                    ? const SizedBox.shrink()
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 18),
                        child: _buildHeroBanner(context, hero),
                      ),
              ),
            if (data.recent.isNotEmpty)
              TvShelfRow(
                title: 'Continue reading'.tl,
                items: data.recent,
                firstCardFocusNode: claimFirstNode(),
                returnIdentity: returnFor('recent'),
                returnFocusNode: widget.returnFocusNode,
                onReturnCardBuilt: widget.onReturnCardBuilt,
                onMoveLeftEdge: widget.onMoveLeftEdge,
                onItemFocused: _onFocusEntry,
                onActivate: (item) =>
                    _open(item, preferDetails: false, shelf: 'recent'),
                onMore: (item) => _showMenu(item, 'recent'),
                onViewAll: () => widget.onNavigateTo(TvDestination.history),
                viewAllLabel: 'History'.tl,
              ),
            if (data.later.isNotEmpty)
              TvShelfRow(
                title: 'Read later'.tl,
                items: data.later,
                firstCardFocusNode: claimFirstNode(),
                returnIdentity: returnFor('later'),
                returnFocusNode: widget.returnFocusNode,
                onReturnCardBuilt: widget.onReturnCardBuilt,
                onMoveLeftEdge: widget.onMoveLeftEdge,
                onItemFocused: _onFocusEntry,
                onActivate: (item) =>
                    _open(item, preferDetails: true, shelf: 'later'),
                onMore: (item) => _showMenu(item, 'later'),
              ),
            if (data.favorites.isNotEmpty)
              TvShelfRow(
                title: 'Favorites'.tl,
                items: data.favorites,
                firstCardFocusNode: claimFirstNode(),
                returnIdentity: returnFor('favorites'),
                returnFocusNode: widget.returnFocusNode,
                onReturnCardBuilt: widget.onReturnCardBuilt,
                onMoveLeftEdge: widget.onMoveLeftEdge,
                onItemFocused: _onFocusEntry,
                onActivate: (item) =>
                    _open(item, preferDetails: true, shelf: 'favorites'),
                onMore: (item) => _showMenu(item, 'favorites'),
                onViewAll: () => widget.onNavigateTo(TvDestination.favorites),
                viewAllLabel: 'All'.tl,
              ),
            if (data.libraries.isNotEmpty) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(
                  'WebDAV Comic Library'.tl,
                  style: Theme.of(context).textTheme.titleLarge,
                ),
              ),
              SizedBox(
                height: 86,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  padding: const EdgeInsets.symmetric(
                    vertical: 6,
                    horizontal: 4,
                  ),
                  itemCount: data.libraries.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 14),
                  itemBuilder: (context, idx) {
                    final lib = data.libraries[idx];
                    return SizedBox(
                      width: 260,
                      child: TvFocusButton(
                        focusNode: idx == 0 ? claimFirstNode() : null,
                        expand: true,
                        icon: Icons.cloud_done_outlined,
                        label: lib.displayName,
                        subtitle: lib.rootPath,
                        onPressed: () => widget.onOpenWebdavLibrary(lib.id),
                        onKeyEvent: (_, event) {
                          if (idx == 0 &&
                              (event is KeyDownEvent ||
                                  event is KeyRepeatEvent) &&
                              event.logicalKey ==
                                  LogicalKeyboardKey.arrowLeft) {
                            widget.onMoveLeftEdge();
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 12),
            ],
            if (data.local.isNotEmpty)
              TvShelfRow(
                title: 'Local comics'.tl,
                items: data.local,
                firstCardFocusNode: claimFirstNode(),
                returnIdentity: returnFor('local'),
                returnFocusNode: widget.returnFocusNode,
                onReturnCardBuilt: widget.onReturnCardBuilt,
                onMoveLeftEdge: widget.onMoveLeftEdge,
                onItemFocused: _onFocusEntry,
                onActivate: (item) =>
                    _open(item, preferDetails: false, shelf: 'local'),
                onMore: (item) => _showMenu(item, 'local'),
                onViewAll: () => widget.onNavigateTo(TvDestination.local),
                viewAllLabel: 'All'.tl,
              ),
          ],
        );
      },
    );
  }

  Widget _buildHeroBanner(BuildContext context, TvComicEntry item) {
    final colors = Theme.of(context).colorScheme;
    final image = item.coverProvider;
    return Container(
      height: 156,
      decoration: BoxDecoration(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: 0.7)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (image != null)
            Opacity(
              opacity: 0.22,
              child: Image(
                image: ResizeImage.resizeIfNeeded(320, null, image),
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => const SizedBox.shrink(),
              ),
            ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.centerLeft,
                end: Alignment.centerRight,
                colors: [
                  colors.surfaceContainerLow.withValues(alpha: 0.96),
                  colors.surfaceContainerLow.withValues(alpha: 0.72),
                  colors.surfaceContainerLow.withValues(alpha: 0.92),
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: SizedBox(
                    width: 90,
                    height: 128,
                    child: image == null
                        ? ColoredBox(
                            color: colors.surfaceContainer,
                            child: const Icon(Icons.menu_book_outlined),
                          )
                        : Image(
                            image: ResizeImage.resizeIfNeeded(240, null, image),
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => ColoredBox(
                              color: colors.surfaceContainer,
                              child: const Icon(Icons.menu_book_outlined),
                            ),
                          ),
                  ),
                ),
                const SizedBox(width: 20),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (item.badgeLabel != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: colors.primaryContainer,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            item.badgeLabel!,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: colors.onPrimaryContainer,
                            ),
                          ),
                        ),
                      Text(
                        item.comic.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 6),
                      Text(
                        [
                          if (item.comic.subtitle?.trim().isNotEmpty == true)
                            item.comic.subtitle!.trim(),
                          item.subtitleText,
                        ].join('  ·  '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyWelcome(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final hasWebdav = DataSync().isConfigured;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Container(
          padding: const EdgeInsets.all(28),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      Icons.auto_stories_rounded,
                      size: 34,
                      color: colors.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        'No comics'.tl,
                        style: Theme.of(context).textTheme.headlineMedium,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Text(
                  'Scan with your phone on local Wi-Fi to set up WebDAV sync or comic libraries, or import local comics.'
                      .tl,
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    color: colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 22),
                Wrap(
                  spacing: 14,
                  runSpacing: 12,
                  children: [
                    TvFocusButton(
                      focusNode: widget.contentFocusNode,
                      icon: Icons.qr_code_2_rounded,
                      label: 'LAN Phone Setup'.tl,
                      variant: TvButtonVariant.primary,
                      onPressed: () =>
                          context.to(() => const TvLanConfigPage()),
                      onKeyEvent: (_, event) {
                        if ((event is KeyDownEvent ||
                                event is KeyRepeatEvent) &&
                            event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                          widget.onMoveLeftEdge();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                    ),
                    if (hasWebdav)
                      TvFocusButton(
                        icon: Icons.sync_rounded,
                        label: 'Sync now'.tl,
                        onPressed: () async {
                          final res = await DataSync().syncData();
                          if (context.mounted) {
                            context.showMessage(
                              message: res.error
                                  ? (res.errorMessage ?? 'Sync failed'.tl)
                                  : 'Sync completed'.tl,
                            );
                          }
                        },
                      ),
                    TvFocusButton(
                      icon: Icons.file_open_outlined,
                      label: 'Import Comics'.tl,
                      onPressed: widget.importing ? null : widget.onImportComic,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
