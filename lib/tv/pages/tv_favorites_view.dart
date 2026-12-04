import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:venera/foundation/appdata.dart';
import 'package:venera/foundation/comic_source/comic_source.dart';
import 'package:venera/foundation/favorites.dart';
import 'package:venera/tv/theme/tv_focus.dart';
import 'package:venera/tv/tv_entries.dart';
import 'package:venera/tv/tv_sync_diagnostics.dart';
import 'package:venera/tv/widgets/tv_comic_grid.dart';
import 'package:venera/utils/translations.dart';

/// 100% TV-native Favorites view supporting local folders and network favorite
/// sources with D-pad filter chips — completely replacing mobile FavoritesPage.
class TvFavoritesView extends StatefulWidget {
  const TvFavoritesView({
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
  State<TvFavoritesView> createState() => _TvFavoritesViewState();
}

class _TvFavoritesViewState extends State<TvFavoritesView> {
  // null means "All local folders"
  String? _selectedLocalFolder;
  FavoriteData? _selectedNetwork;

  // Local folder future
  late Future<List<TvComicEntry>> _localFuture;

  // Network favorite state
  bool _netLoading = false;
  String? _netError;
  Map<String, String>? _netFolders;
  String? _netFolderKey;
  List<TvComicEntry> _netItems = const [];
  int _netPage = 1;
  String? _netNext;
  bool _netHasMore = false;

  List<FavoriteData> get _networkSources =>
      (appdata.settings['favorites'] as List)
          .whereType<String>()
          .toSet()
          .map(getFavoriteDataOrNull)
          .nonNulls
          .toList();

  @override
  void initState() {
    super.initState();
    _localFuture = _loadLocal();
  }

  @override
  void didUpdateWidget(covariant TvFavoritesView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshSignal != widget.refreshSignal) {
      if (_selectedNetwork == null) {
        _localFuture = _loadLocal();
      }
    }
  }

  Future<List<TvComicEntry>> _loadLocal() async {
    final manager = LocalFavoritesManager();
    final folders = manager.folderNames;
    if (_selectedLocalFolder != null &&
        !folders.contains(_selectedLocalFolder)) {
      _selectedLocalFolder = null;
    }
    final target = _selectedLocalFolder == null
        ? folders
        : [_selectedLocalFolder!];
    try {
      final comics = await manager.getComicsInAsync(target);
      final items = await TvComicEntry.resolveAll(comics);
      TvSyncDiagnostics.instance.record('view.favorites', {
        'folders': target.length,
        'read': comics.length,
        'visible': items.length,
      });
      return items;
    } catch (e) {
      TvSyncDiagnostics.instance.failure('view.favorites', e);
      rethrow;
    }
  }

  Future<void> _selectLocal(String? folder) async {
    setState(() {
      _selectedNetwork = null;
      _selectedLocalFolder = folder;
      _localFuture = _loadLocal();
    });
  }

  Future<void> _selectNetwork(FavoriteData source) async {
    setState(() {
      _selectedNetwork = source;
      _netLoading = true;
      _netError = null;
      _netFolders = null;
      _netFolderKey = null;
      _netItems = const [];
      _netPage = 1;
      _netNext = null;
      _netHasMore = false;
    });
    if (source.multiFolder && source.loadFolders != null) {
      final res = await source.loadFolders!();
      if (!mounted || _selectedNetwork?.key != source.key) return;
      if (res.error) {
        setState(() {
          _netLoading = false;
          _netError = res.errorMessage;
        });
        return;
      }
      final folders = res.data;
      setState(() {
        _netFolders = folders;
        _netFolderKey = folders.keys.firstOrNull;
      });
      if (_netFolderKey != null) {
        await _loadNetworkPage(reset: true);
      } else {
        setState(() => _netLoading = false);
      }
    } else {
      await _loadNetworkPage(reset: true);
    }
  }

  Future<void> _loadNetworkPage({required bool reset}) async {
    final source = _selectedNetwork;
    if (source == null) return;
    setState(() {
      _netLoading = true;
      _netError = null;
      if (reset) {
        _netItems = const [];
        _netPage = 1;
        _netNext = null;
      }
    });
    try {
      final res = source.loadNext != null
          ? await source.loadNext!(_netNext, _netFolderKey)
          : await source.loadComic!(_netPage, _netFolderKey);
      if (!mounted || _selectedNetwork?.key != source.key) return;
      if (res.error) {
        setState(() {
          _netLoading = false;
          _netError = res.errorMessage;
        });
        return;
      }
      final resolved = await TvComicEntry.resolveAll(res.data);
      if (!mounted || _selectedNetwork?.key != source.key) return;
      setState(() {
        _netLoading = false;
        _netItems = reset ? resolved : [..._netItems, ...resolved];
        if (source.loadNext != null) {
          _netNext = res.subData?.toString();
          _netHasMore = _netNext != null && _netNext!.isNotEmpty;
        } else {
          final maxPage = res.subData is int ? res.subData as int : _netPage;
          _netHasMore = _netPage < maxPage;
          _netPage++;
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _netLoading = false;
        _netError = e.toString();
      });
    }
  }

  void _open(TvComicEntry item) {
    if (item.canOpenDetails) {
      TvComicActions.openDetails(
        context,
        item,
        onBeforeNavigate: () => widget.onRememberCard?.call(item),
      );
    } else if (item.canRead) {
      TvComicActions.read(
        context,
        item,
        onBeforeNavigate: () => widget.onRememberCard?.call(item),
      );
    } else {
      TvComicActions.showCardMenu(context, item);
    }
  }

  @override
  Widget build(BuildContext context) {
    final manager = LocalFavoritesManager();
    final folders = manager.folderNames;
    final netSources = _networkSources;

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
                  label: 'All'.tl,
                  icon: Icons.bookmarks_outlined,
                  selected:
                      _selectedNetwork == null && _selectedLocalFolder == null,
                  onPressed: () => _selectLocal(null),
                  onKeyEvent: (_, event) {
                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                        event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                      widget.onMoveLeftEdge();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
                for (final folder in folders) ...[
                  const SizedBox(width: 10),
                  TvFocusChip(
                    label: manager.folderTree.pathLabel(folder),
                    icon: Icons.folder_outlined,
                    selected:
                        _selectedNetwork == null &&
                        _selectedLocalFolder == folder,
                    onPressed: () => _selectLocal(folder),
                  ),
                ],
                for (final net in netSources) ...[
                  const SizedBox(width: 10),
                  TvFocusChip(
                    label: net.title,
                    icon: Icons.cloud_outlined,
                    selected: _selectedNetwork?.key == net.key,
                    onPressed: () => _selectNetwork(net),
                  ),
                ],
              ],
            ),
          ),
        ),
        if (_selectedNetwork != null &&
            _netFolders != null &&
            _netFolders!.isNotEmpty)
          SliverToBoxAdapter(
            child: SizedBox(
              height: 48,
              child: ListView(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 4),
                children: [
                  for (final entry in _netFolders!.entries) ...[
                    TvFocusChip(
                      label: entry.value,
                      selected: _netFolderKey == entry.key,
                      onPressed: () {
                        setState(() => _netFolderKey = entry.key);
                        _loadNetworkPage(reset: true);
                      },
                    ),
                    const SizedBox(width: 10),
                  ],
                ],
              ),
            ),
          ),
        const SliverToBoxAdapter(child: SizedBox(height: 8)),
        if (_selectedNetwork != null)
          ..._buildNetworkSlivers()
        else
          FutureBuilder<List<TvComicEntry>>(
            future: _localFuture,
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
              if (snapshot.hasError) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: TvFocusButton(
                      autofocus: true,
                      label: 'Retry'.tl,
                      subtitle: 'Load failed'.tl,
                      onPressed: () =>
                          setState(() => _localFuture = _loadLocal()),
                    ),
                  ),
                );
              }
              final items = snapshot.data ?? const [];
              if (items.isEmpty) {
                return SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      'No comics'.tl,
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
                onActivate: _open,
                onMore: (item) => TvComicActions.showCardMenu(
                  context,
                  item,
                  onMutated: () => setState(() => _localFuture = _loadLocal()),
                ),
              );
            },
          ),
      ],
    );
  }

  List<Widget> _buildNetworkSlivers() {
    if (_netLoading && _netItems.isEmpty) {
      return const [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.all(40),
            child: Center(child: CircularProgressIndicator()),
          ),
        ),
      ];
    }
    if (_netError != null && _netItems.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(_netError!, style: Theme.of(context).textTheme.bodyLarge),
                const SizedBox(height: 14),
                TvFocusButton(
                  icon: Icons.refresh_rounded,
                  label: 'Retry'.tl,
                  variant: TvButtonVariant.primary,
                  onPressed: () => _loadNetworkPage(reset: true),
                ),
              ],
            ),
          ),
        ),
      ];
    }
    if (_netItems.isEmpty) {
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: Text(
              'No comics'.tl,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ),
        ),
      ];
    }
    return [
      TvComicSliverGrid(
        items: _netItems,
        returnIdentity: widget.returnIdentity,
        returnFocusNode: widget.returnFocusNode,
        onReturnCardBuilt: widget.onReturnCardBuilt,
        onMoveLeftEdge: widget.onMoveLeftEdge,
        onActivate: _open,
        onMore: (item) => TvComicActions.showCardMenu(context, item),
      ),
      if (_netHasMore)
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Center(
              child: TvFocusButton(
                icon: Icons.expand_more_rounded,
                label: _netLoading ? 'Loading...'.tl : 'Load more'.tl,
                onPressed: _netLoading
                    ? null
                    : () => _loadNetworkPage(reset: false),
              ),
            ),
          ),
        ),
    ];
  }
}
