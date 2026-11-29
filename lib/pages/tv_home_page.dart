import 'package:flutter/material.dart';
import 'package:venera/components/components.dart';
import 'package:venera/components/tv_focus_card.dart';
import 'package:venera/foundation/app.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/comic_state_repository.dart';
import 'package:venera/foundation/comic_type.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/foundation/history.dart';
import 'package:venera/foundation/local.dart';
import 'package:venera/foundation/read_later.dart';
import 'package:venera/foundation/reading_widget.dart';
import 'package:venera/pages/comic_details_page/comic_page.dart';
import 'package:venera/pages/disclaimer.dart';
import 'package:venera/pages/favorites/favorites_page.dart';
import 'package:venera/pages/reader/reader.dart';
import 'package:venera/pages/settings/settings_page.dart';
import 'package:venera/pages/settings/tv_pairing_page.dart';
import 'package:venera/utils/import_comic.dart';
import 'package:venera/utils/translations.dart';

enum _Shelf { home, favorites, history, settings, local, later }

class TvHomePage extends StatefulWidget {
  const TvHomePage({super.key});

  @override
  State<TvHomePage> createState() => _TvHomePageState();
}

class _TvHomePageState extends State<TvHomePage> with RouteAware {
  _Shelf shelf = _Shelf.home;
  final selectedFolders = <String>{};
  static const labels = [
    'Home',
    'Favorites',
    'History',
    'Settings',
    'Local comics',
    'Read later',
  ];
  static const icons = [
    Icons.home_outlined,
    Icons.bookmark_outline,
    Icons.history,
    Icons.settings_outlined,
    Icons.folder_outlined,
    Icons.watch_later_outlined,
  ];
  late final stores = Listenable.merge([
    HistoryManager(),
    LocalFavoritesManager(),
    ReadLaterManager(),
    App.local,
    appdata.settings,
    ComicSourceManager(),
  ]);
  bool importing = false;

  late Future<List<_TvEntry>> entries;
  final cardFocus = FocusNode(debugLabel: 'TV shelf return card');
  (ComicType, String)? returnCard;
  bool openedCard = false;
  bool restoreCard = false;
  final navigationFocus = FocusNode(debugLabel: 'TV navigation');
  final navigationButtons = List.generate(4, (_) => FocusNode());
  bool navigationFocused = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route is PageRoute) App.rootRouteObserver.subscribe(this, route);
  }

  @override
  void didPopNext() {
    if (!openedCard) return;
    openedCard = false;
    setState(() => restoreCard = true);
  }

  void rememberCard(_TvEntry item) {
    setState(() {
      returnCard = (item.type, item.comic.id);
      openedCard = true;
      restoreCard = false;
    });
  }

  void focusReturnedCard() {
    if (!restoreCard) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !restoreCard ||
          ModalRoute.of(context)?.isCurrent != true) {
        return;
      }
      final card = cardFocus.context;
      if (card == null || !cardFocus.canRequestFocus) return;
      restoreCard = false;
      cardFocus.requestFocus();
      Scrollable.ensureVisible(
        card,
        alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
      );
    });
  }

  @override
  void initState() {
    super.initState();
    // Shared comic tiles navigate through the main navigator on every platform.
    App.mainNavigatorKey = App.rootNavigatorKey;
    entries = loadEntries();
    stores.addListener(refresh);
  }

  @override
  void dispose() {
    App.rootRouteObserver.unsubscribe(this);
    cardFocus.dispose();
    navigationFocus.dispose();
    for (final node in navigationButtons) {
      node.dispose();
    }
    stores.removeListener(refresh);
    if (App.mainNavigatorKey == App.rootNavigatorKey) {
      App.mainNavigatorKey = null;
    }
    super.dispose();
  }

  void refresh() => setState(() {
    entries = loadEntries();
  });

  void select(_Shelf value) {
    if (shelf == value) return;
    returnCard = null;
    openedCard = false;
    restoreCard = false;
    shelf = value;
    refresh();
  }

  Future<List<_TvEntry>> loadEntries() async {
    final current = shelf;
    final favorites = LocalFavoritesManager();
    selectedFolders.retainAll(favorites.folderNames);
    final comics = switch (current) {
      _Shelf.home => HistoryManager().getRecent(),
      _Shelf.history => await HistoryManager().getAllAsync(),
      _Shelf.favorites => await favorites.getComicsInAsync(
        selectedFolders.isEmpty
            ? favorites.folderNames
            : selectedFolders.toList(),
      ),
      _Shelf.local => App.local.getComics(LocalSortType.defaultSort),
      _Shelf.later => ReadLaterManager().getAll(),
      _Shelf.settings => <Comic>[],
    };
    final items = <_TvEntry>[];
    final localItems = <_TvEntry>[];
    for (final comic in comics) {
      final item = _TvEntry(comic);
      if (!item.visible) continue;
      items.add(item);
      if (!item.canRead && item.local != null) localItems.add(item);
    }
    final statuses = await loadLocalComicStatuses([
      for (final item in localItems) item.local!,
    ]);
    for (var i = 0; i < statuses.length; i++) {
      localItems[i].onDisk = statuses[i] == LocalComicStatus.downloaded;
    }
    return current == _Shelf.home
        ? items.where((item) => item.canRead).toList()
        : items;
  }

  void showUnavailable() =>
      context.showMessage(message: 'This comic is no longer available'.tl);

  Future<void> read(_TvEntry item) async {
    final local = item.resolveLocal();
    if (local != null) {
      final status = (await loadLocalComicStatuses([local])).single;
      if (!mounted) return;
      if (status == LocalComicStatus.downloaded) {
        rememberCard(item);
        local.read();
        return;
      }
    }
    if (item.type.comicSource?.loadComicInfo == null) {
      showUnavailable();
      refresh();
      return;
    }
    rememberCard(item);
    await context.to(
      () =>
          ReaderWithLoading(id: item.comic.id, sourceKey: item.type.sourceKey),
    );
  }

  void details(_TvEntry item) {
    final local = item.resolveLocal();
    if (local == null && item.type.comicSource?.loadComicInfo == null) {
      showUnavailable();
      return;
    }
    rememberCard(item);
    context.to(
      () => ComicPage(
        id: local?.id ?? item.comic.id,
        sourceKey: item.type.sourceKey,
        title: item.comic.title,
        cover: item.comic.cover,
      ),
    );
  }

  void editFavorite(_TvEntry item) {
    final manager = LocalFavoritesManager();
    final comic = item.comic;
    // Preserve the original folder row when editing a synced favorite.
    final target =
        comic is FavoriteItem || manager.find(comic.id, item.type).isNotEmpty
        ? comic
        : item.resolveLocal() ?? comic;
    final source = item.type.comicSource;
    showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: Text(target.title, maxLines: 2, overflow: TextOverflow.ellipsis),
        content: SizedBox(
          width: 500,
          height: 400,
          child: ComicFavoriteList(
            cid: target.id,
            type: item.type,
            favoriteItem: target is FavoriteItem
                ? target
                : FavoriteItem(
                    id: target.id,
                    name: target.title,
                    coverPath: target.cover,
                    author: target.subtitle ?? '',
                    type: item.type,
                    tags: target.tags ?? [],
                  ),
            comicSource: source,
            hasNetwork: source?.favoriteData != null && source!.isLogged,
            favoriteId: target.favoriteId,
            isFavorite: null,
            localFolders: manager.folderNames,
            added: manager.find(target.id, item.type),
            closeOnFavorite: false,
            onFavorite: (_, _) {},
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialog),
            child: Text('Done'.tl),
          ),
        ],
      ),
    );
  }

  void removeHistory(History record) {
    final clear =
        appdata.settings['clearReadingProgressOnSingleHistoryDelete'] == true;
    showConfirmDialog(
      context: context,
      title: 'Remove history'.tl,
      content: clear
          ? 'Delete this history entry and clear its reading progress? Reading time statistics will be kept.'
                .tl
          : 'Delete @c histories?'.tlParams({'c': 1}),
      onConfirm: () async {
        final manager = HistoryManager();
        try {
          if (clear) {
            await manager.clearReadingProgress(record.id, record.type);
          } else {
            manager.hide(record.id, record.type);
          }
        } catch (error) {
          if (mounted) context.showMessage(message: error.toString());
        }
      },
    );
  }

  Future<void> openNetworkFavorites() async {
    final sources = (appdata.settings['favorites'] as List)
        .whereType<String>()
        .toSet()
        .map(getFavoriteDataOrNull)
        .nonNulls
        .toList();
    final selected = await showDialog<FavoriteData>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text('Network Favorites'.tl),
        children: [
          for (final source in sources)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, source),
              child: Text(source.title),
            ),
          if (sources.isEmpty)
            SimpleDialogOption(
              onPressed: () {
                Navigator.pop(dialog);
                showPopUpWidget(context, setFavoritesPagesWidget());
              },
              child: Text('Network Favorite Pages'.tl),
            ),
        ],
      ),
    );
    if (!mounted || selected == null) return;
    // FavoritesPage restores this selection and hosts the network folder UI.
    appdata.implicitData['favoriteFolder'] = {
      'name': selected.key,
      'isNetwork': true,
    };
    await context.to(() => const Scaffold(body: FavoritesPage()));
  }

  Future<void> importComic() async {
    setState(() => importing = true);
    try {
      await const ImportComic().files();
    } catch (error) {
      if (mounted) context.showMessage(message: error.toString());
    } finally {
      if (mounted) setState(() => importing = false);
    }
  }

  Widget action(String label, IconData icon, VoidCallback callback) =>
      OutlinedButton.icon(
        onPressed: callback,
        icon: Icon(icon),
        label: Text(label.tl),
      );

  Future<void> chooseFolders() async {
    final favorites = LocalFavoritesManager();
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(
        builder: (context, updateDialog) => AlertDialog(
          title: Text('Favorites'.tl),
          content: SizedBox(
            width: 460,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    autofocus: true,
                    title: Text('All'.tl),
                    trailing: selectedFolders.isEmpty
                        ? const Icon(Icons.check)
                        : null,
                    onTap: () {
                      selectedFolders.clear();
                      Navigator.pop(dialog);
                    },
                  ),
                  for (final name in favorites.folderNames)
                    CheckboxListTile(
                      title: Text(favorites.folderTree.pathLabel(name)),
                      value: selectedFolders.contains(name),
                      onChanged: (selected) => updateDialog(() {
                        selected == true
                            ? selectedFolders.add(name)
                            : selectedFolders.remove(name);
                      }),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text('Done'.tl),
            ),
          ],
        ),
      ),
    );
    if (mounted) refresh();
  }

  Future<void> showCardActions(_TvEntry item) async {
    final selected = await showDialog<String>(
      context: context,
      builder: (dialog) => SimpleDialog(
        title: Text(
          item.comic.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        children: [
          for (final label in [
            if (item.canRead) 'Read',
            if (item.canOpenDetails) 'Details',
            'Favorite',
            if (item.comic is History) 'Remove history',
            'Cancel',
          ])
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialog, label),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(label.tl),
              ),
            ),
        ],
      ),
    );
    if (!mounted) return;
    switch (selected) {
      case 'Read':
        await read(item);
      case 'Details':
        details(item);
      case 'Favorite':
        editFavorite(item);
      case 'Remove history':
        removeHistory(item.comic as History);
    }
  }

  void showSources() => showDialog<void>(
    context: context,
    builder: (dialog) => AlertDialog(
      title: Text('Comic Sources'.tl),
      scrollable: true,
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Manage sources on your phone, then restore a WebDAV backup on TV.'
                .tl,
          ),
          const SizedBox(height: 16),
          for (final source in ComicSource.all())
            ListTile(title: Text(source.name)),
        ],
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.pop(dialog),
          child: Text('Close'.tl),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return PopScope(
      canPop: shelf == _Shelf.home && navigationFocused,
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (navigationFocused) select(_Shelf.home);
        navigationButtons[shelf.index < 4 ? shelf.index : 0].requestFocus();
      },
      child: Scaffold(
        body: SafeArea(
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: MediaQuery.sizeOf(context).width * 0.05,
              vertical: 16,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Focus(
                  focusNode: navigationFocus,
                  canRequestFocus: false,
                  onFocusChange: (value) =>
                      setState(() => navigationFocused = value),
                  child: Row(
                    children: [
                      if (MediaQuery.sizeOf(context).width >= 850)
                        Expanded(
                          child: Text(
                            'VeneraX TV',
                            style: Theme.of(context).textTheme.titleLarge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      for (final tab in _Shelf.values.take(4))
                        Expanded(
                          child: Padding(
                            padding: const EdgeInsets.only(left: 4),
                            child: TextButton(
                              autofocus: tab == _Shelf.home,
                              focusNode: navigationButtons[tab.index],
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 10,
                                ),
                                backgroundColor: shelf == tab
                                    ? colors.secondaryContainer
                                    : null,
                              ),
                              onPressed: () => select(tab),
                              child: Text(
                                labels[tab.index].tl,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(child: FocusTraversalGroup(child: content())),
                const SizedBox(height: 8),
                Text(
                  'D-pad: browse   OK: open   Hold OK: more   Back: navigation'
                      .tl,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget content() {
    return CustomScrollView(
      key: PageStorageKey(shelf),
      slivers: [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              (shelf == _Shelf.home ? 'Continue reading' : labels[shelf.index])
                  .tl,
              style: Theme.of(context).textTheme.headlineMedium,
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            children: [
              if (shelf == _Shelf.local)
                OutlinedButton.icon(
                  onPressed: importing ? null : importComic,
                  icon: const Icon(Icons.file_open_outlined),
                  label: Text('Import Comics'.tl),
                ),
              if (shelf == _Shelf.settings) ...[
                action(
                  'Pair with phone',
                  Icons.phonelink,
                  () => context.to(() => const TvPairingPage()),
                ),
                action('Comic Sources', Icons.extension_outlined, showSources),
                action(
                  'WebDAV Sync',
                  Icons.sync,
                  () => context.to(
                    () => const DataSyncSettings(section: 'WebDAV Sync'),
                  ),
                ),
                action(
                  'Cache',
                  Icons.storage_outlined,
                  () => context.to(
                    () => const DataSyncSettings(
                      storageOnly: true,
                      section: 'Cache',
                    ),
                  ),
                ),
                action(
                  'User Agreement & Disclaimer',
                  Icons.article_outlined,
                  () => showDisclaimerDialog(context),
                ),
              ],
              if (shelf == _Shelf.favorites) ...[
                action('Choose folders', Icons.folder_outlined, chooseFolders),
                action(
                  'Network Favorites',
                  Icons.cloud_outlined,
                  openNetworkFavorites,
                ),
              ],
            ],
          ),
        ),
        if (shelf == _Shelf.settings)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.only(top: 22),
              child: Text(
                'Use your phone for typing and source setup. Reading stays on TV.'
                    .tl,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
          ),
        if (shelf != _Shelf.settings)
          FutureBuilder<List<_TvEntry>>(
            future: entries,
            builder: (context, snapshot) {
              if (!snapshot.hasData &&
                  snapshot.connectionState != ConnectionState.done) {
                return const SliverToBoxAdapter(
                  child: LinearProgressIndicator(),
                );
              }
              if (snapshot.hasError) {
                return SliverToBoxAdapter(
                  child: action('Retry', Icons.refresh, refresh),
                );
              }
              final items = snapshot.requireData;
              if (items.isEmpty) {
                return SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 24),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'No comics'.tl,
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'Open a local comic or restore your library with WebDAV.'
                              .tl,
                        ),
                        const SizedBox(height: 18),
                        Wrap(
                          spacing: 16,
                          runSpacing: 12,
                          children: [
                            OutlinedButton.icon(
                              onPressed: importing ? null : importComic,
                              icon: const Icon(Icons.file_open_outlined),
                              label: Text('Import Comics'.tl),
                            ),
                            action(
                              'Pair with phone',
                              Icons.phonelink,
                              () => context.to(() => const TvPairingPage()),
                            ),
                            action(
                              'WebDAV Sync',
                              Icons.sync,
                              () => context.to(
                                () => const DataSyncSettings(
                                  section: 'WebDAV Sync',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }
              if (shelf != _Shelf.history) return grid(items);
              final days = <DateTime, List<_TvEntry>>{};
              for (final item in items) {
                final date = DateUtils.dateOnly(
                  (item.comic as History).time.toLocal(),
                );
                (days[date] ??= []).add(item);
              }
              final today = DateUtils.dateOnly(DateTime.now());
              final yesterday = DateTime(
                today.year,
                today.month,
                today.day - 1,
              );
              return SliverMainAxisGroup(
                slivers: [
                  for (final day in days.entries) ...[
                    SliverToBoxAdapter(
                      child: Text(
                        day.key == today
                            ? 'Today'.tl
                            : day.key == yesterday
                            ? 'Yesterday'.tl
                            : MaterialLocalizations.of(
                                context,
                              ).formatFullDate(day.key),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    grid(day.value),
                  ],
                ],
              );
            },
          ),
        if (shelf == _Shelf.home)
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 16),
              child: Wrap(
                spacing: 16,
                runSpacing: 12,
                children: [
                  for (final tab in [_Shelf.local, _Shelf.later])
                    action(
                      labels[tab.index],
                      icons[tab.index],
                      () => select(tab),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget grid(List<_TvEntry> items) => SliverPadding(
    padding: const EdgeInsets.symmetric(vertical: 12),
    sliver: SliverGrid.builder(
      gridDelegate: SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 240,
        mainAxisExtent: (MediaQuery.sizeOf(context).height * 0.52).clamp(
          230,
          340,
        ),
        mainAxisSpacing: 18,
        crossAxisSpacing: 18,
      ),
      itemCount: items.length,
      findChildIndexCallback: (key) {
        if (key is! ValueKey<(ComicType, String)>) return null;
        final index = items.indexWhere(
          (item) => (item.type, item.comic.id) == key.value,
        );
        return index < 0 ? null : index;
      },
      itemBuilder: (context, index) {
        final item = items[index];
        final comic = item.comic;
        final isReturnCard = returnCard == (item.type, comic.id);
        if (isReturnCard) focusReturnedCard();
        final image = item.canRead
            ? findImageProvider(item.local ?? comic)
            : null;
        final progress = item.local != null || comic is! History
            ? HistoryManager().find(item.local?.id ?? comic.id, item.type)
            : comic;
        final primaryIsDetails =
            shelf == _Shelf.favorites || shelf == _Shelf.later;
        return TvFocusCard(
          key: ValueKey((item.type, comic.id)),
          focusNode: isReturnCard ? cardFocus : null,
          onPressed: () {
            if (primaryIsDetails && item.canOpenDetails) {
              details(item);
            } else if (item.canRead) {
              read(item);
            } else {
              showCardActions(item);
            }
          },
          onMore: () => showCardActions(item),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: image == null
                    ? const Icon(Icons.menu_book_outlined)
                    : Image(
                        image: ResizeImage.resizeIfNeeded(320, null, image),
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) =>
                            const Icon(Icons.menu_book_outlined),
                      ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      comic.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.titleMedium?.copyWith(fontSize: 18),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      !item.canRead
                          ? 'This comic is no longer available'.tl
                          : progress?.description ?? 'Start reading'.tl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _TvEntry {
  _TvEntry(this.comic);
  final Comic comic;
  late final type = comic is ReadLaterItem
      ? (comic as ReadLaterItem).type
      : readingWidgetComicType(comic);
  late final local = resolveLocal();
  bool onDisk = false;

  LocalComic? resolveLocal() {
    final copy = App.local.find(comic.id, type);
    if (type != ComicType.local) return copy;
    // Imported ids can be reused after deletion, or differ between devices.
    if (copy != null) return copy.title == comic.title ? copy : null;
    return App.local.findSyncedCopy(comic.id, comic.title);
  }

  bool get canRead => onDisk || type.comicSource?.loadComicInfo != null;
  bool get canOpenDetails =>
      local != null || type.comicSource?.loadComicInfo != null;

  bool get visible {
    if ((appdata.settings['blockedWords'] as List).isEmpty &&
        (appdata.settings['blockedTags'] as List).isEmpty) {
      return true;
    }
    if (isBlocked(comic) != null) return false;
    final target = local ?? comic;
    if (canOpenDetails) return isReadingWidgetHistoryVisible(target);
    // A removed source can still have cached tags and a removable history row.
    final info = const ComicStateRepository().displayInfoFor(comic);
    if ((appdata.settings['blockedTags'] as List).isNotEmpty &&
        info.tags.isEmpty) {
      return false;
    }
    return isBlocked(
          Comic(
            comic.title,
            '',
            comic.id,
            comic.subtitle,
            info.tags,
            info.description ?? '',
            type.sourceKey,
            null,
            null,
          ),
        ) ==
        null;
  }
}
